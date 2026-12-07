! AI Generated
module mNetwork
    !! Ordered container of neural network layers with a chained forward pass.
    !!
    !! This module provides the public `Network` type: an ordered stack of
    !! polymorphic `AbstractLayer` objects that maps one input vector to one
    !! output vector by feeding the result of layer *i* into layer *i+1*. It
    !! is the container the training loop builds on, so it stays deliberately
    !! generic: it only ever talks to its layers through the `forward`,
    !! `backward`, `input_size`, `output_size` and `parameter_count` bindings
    !! of `AbstractLayer`, never through a concrete layer type, and to the
    !! loss only through the `value`/`gradient` bindings of `Loss`.
    !!
    !! Ownership: `network_init` deep-copies the caller's layers, so a
    !! network is independent of the objects it was built from (no aliasing,
    !! no dangling reference when the caller's temporaries go out of scope).
    !! The consequence is that the original layer variables are *not* views
    !! into the network — the future training driver mutates the parameters
    !! the network owns, which is exactly why copies are the safer semantic.
    !!
    !! Design note (why a `NetworkLayer` wrapper): Fortran polymorphic arrays
    !! are homogeneous — a `class(AbstractLayer)` array carries a single
    !! dynamic type — and gfortran additionally rejects `allocate` of such an
    !! array because its base type is abstract ("Allocate target ... of the
    !! base ABSTRACT type ... requires a type-spec or SOURCE expr"). The stack
    !! is therefore stored as an array of the concrete `NetworkLayer` wrapper,
    !! each slot owning a scalar `class(AbstractLayer), allocatable` filled
    !! with `allocate(..., source=)`. This is what lets the network deep-copy
    !! and hold layers of any `AbstractLayer` extension while compiling
    !! cleanly under `-std=f2008`.
    !!
    !! Design note (why `AbstractLayer%input_size` exists): checking that
    !! layer *i* can feed layer *i+1* needs the *input* width of the
    !! consumer, which the original `output_size`-only interface could not
    !! answer. Letting `matmul` blow up on a mismatched vector is neither
    !! fail-fast nor portable (without `-fcheck=all` it is undefined
    !! behaviour), so `mAbstractLayer` gained an `input_size` deferred
    !! binding (implemented by `DenseLayer`) and `network_forward` validates
    !! the whole stack up front, naming the offending layer pair.
    !!
    !! Design note (fail-fast errors): the shape checks terminate the program
    !! with a message on the error unit. This is a documented, deliberate
    !! exception to the "no I/O and no abort inside the library" rule and to
    !! the `ierr`/`last_error` status-code model of
    !! `docs/memory/API_DESIGN.md` (section 6): this feature explicitly
    !! requires a clear, immediate message and Fortran has no exceptions.
    !! The checks migrate to status codes when the training driver lands.
    !!
    !! Design note (backward driver): `network_backward` is the chain-rule
    !! driver of the backpropagation feature
    !! (`features/20261207_01_backprop-loss.md`). It runs the forward pass to
    !! obtain the prediction, seeds the output gradient with
    !! `loss_fn%gradient(y_pred, y_true)` and walks the stack in reverse
    !! calling each layer's `backward` binding, filling one `LayerGradient`
    !! per layer. (The loss dummy is named `loss_fn`, not `loss`, because a
    !! dummy identical — ignoring case — to the imported derived type `Loss`
    !! breaks gfortran's type resolution; likewise `mDenseLayer`'s activation
    !! dummy is `act`.)
    !! The network is never mutated — gradients are computed here and applied
    !! by an optimizer in the training-loop feature — and the layers stay the
    !! only ones that know how to differentiate themselves, so the driver
    !! never names a concrete layer type.
    !!
    !! @author Fortran-Neural-Network project
    !! @version 0.6.0
    !! @license MIT

    use, intrinsic :: iso_fortran_env, only: real64

    use mAbstractLayer, only: AbstractLayer
    use mLosses, only: Loss

    implicit none

    private

    public :: Network
    public :: network_init
    public :: LayerGradient
    public :: network_backward

    ! Capacity (characters) of the composed shape diagnostics: layer indices,
    ! vector lengths plus the surrounding text, so no magic length appears in
    ! the internal writes that build the fail-fast messages.
    integer, parameter :: msg_len = 200

    !! Thin owning wrapper around one polymorphic layer (private helper type).
    !!
    !! A Fortran `class(AbstractLayer)` array is homogeneous (one dynamic type
    !! for all elements) and gfortran rejects a bare `allocate` of it because
    !! the base type is abstract. Storing an array of this concrete wrapper
    !! instead gives every slot its own `class(AbstractLayer), allocatable`
    !! scalar, allocated element-wise with `source=`, so slots are independent
    !! and may hold different `AbstractLayer` extensions. It stays private:
    !! callers only ever interact with a `Network` through `network_init`,
    !! `%forward` and `%parameter_count`, so the representation is free to
    !! change without touching the public API.
    type :: NetworkLayer
        class(AbstractLayer), allocatable :: layer  !! Owned layer (any AbstractLayer extension)
    end type NetworkLayer

    !! Per-layer forward cache: the single input vector a layer consumed.
    !!
    !! Backpropagation needs each layer's input `a_prev` to form the weight
    !! gradient's outer product `dW = outer(delta, a_prev)`, but the backward
    !! walk runs in the opposite direction to the forward pass that produced
    !! those inputs. Recomputing the whole chain for every layer would be
    !! quadratic, so `network_backward` stores the inputs it already computed
    !! while walking forwards. Private: callers only ever see the
    !! `LayerGradient` array that comes out of the driver.
    type :: LayerCache
        real(real64), allocatable :: input(:)  !! Input vector the layer consumed (a_prev)
    end type LayerCache

    !! Parameter gradients of one layer, as produced by `network_backward`.
    !!
    !! One entry per layer of the network, ordered input -> output, holding
    !! the `dL/dW` and `dL/db` of that layer for a single example. The
    !! components are private so the container cannot be reshaped from the
    !! outside; read them through the `%weights` / `%bias` accessors. The
    !! gradients are *computed*, not applied: the optimizer (`mOptimizers`)
    !! consumes them in the training-loop feature.
    type :: LayerGradient
        private
        real(real64), allocatable :: d_weights(:, :)  !! dL/dW (n_out x n_in)
        real(real64), allocatable :: d_bias(:)        !! dL/db (n_out)
    contains
        ! Explicit `public` on each accessor: the `private` component-part
        ! sets the type's default accessibility to private, which would
        ! otherwise also hide these bindings.
        procedure, public :: weights => layer_gradient_weights  !! Copy of dL/dW
        procedure, public :: bias => layer_gradient_bias       !! Copy of dL/db
    end type LayerGradient

    !! Ordered stack of layers: input vector enters layer 1, answer leaves the last.
    !!
    !! `items` holds the topology and, through each wrapper's owned
    !! polymorphic `layer`, all of the parameters. Invariant established by
    !! `network_init`: every element of `items` is allocated and its `layer`
    !! component is allocated and holds a concrete layer of a type extending
    !! `AbstractLayer`; an uninitialized network has no storage at all
    !! (`parameter_count` = 0).
    !!
    !! `items` is a private component: the container's contract is the two
    !! bindings below (plus `network_init`), so its representation can change
    !! freely. Inspect the network through `%forward` / `%parameter_count`
    !! rather than reaching into the stack.
    type :: Network
        private
        type(NetworkLayer), allocatable :: items(:)  !! Wrapper stack, ordered input -> output
    contains
        ! Explicit `public` on each binding: the `private` component-part sets
        ! the type's default accessibility to private, which would otherwise
        ! also hide these bindings and break the public API.
        procedure, public :: forward => network_forward  !! Chain layers on one input vector
        procedure, public :: parameter_count => network_parameter_count  !! Total trainable params
    end type Network

contains

    subroutine network_init(net, layers)
        !! Build `net` as an owning deep copy of the ordered layer list.
        !!
        !! `layers(1)` is the layer the input vector is pushed through first
        !! and `layers(size(layers))` the last: the order of the argument is
        !! the data-flow order of the network. Every element is copied rather
        !! than aliased, so the caller may change or destroy its own layer
        !! objects afterwards without disturbing `net`.
        !!
        !! Allocates and copies polymorphic components, so this routine is
        !! not `pure` (same split as `dense_init`: construction impure,
        !! evaluation pure — `network_parameter_count` stays pure and
        !! `network_forward` is impure only because of its fail-fast checks).
        !!
        !! Repeated init on the same variable is safe, mirroring
        !! `dense_init`: the previous stack is released first, so
        !! re-initializing or resizing an allocated network does not abort.
        !! Passing a zero-length list yields an empty network.
        !!
        !! The topology is intentionally NOT validated here: a mismatched
        !! stack is rejected by `network_forward`, which names the offending
        !! layer pair, so an inconsistent network can still be inspected.
        class(Network), intent(inout) :: net          !! Network (re)initialized in place
        class(AbstractLayer), intent(in) :: layers(:)  !! Ordered layer list (input -> output)

        integer :: i  ! Index over the layer list being copied

        ! Release the previous stack first (the `dense_init` idempotency
        ! pattern): deallocating the wrapper array finalizes each element's
        ! allocatable `layer` component too, so re-init never leaks or aborts.
        if (allocated(net%items)) deallocate(net%items)

        ! Allocate the concrete wrapper array — never a polymorphic layer
        ! array, which gfortran rejects for an abstract base type — so every
        ! slot is a fresh, unallocated `layer` ready to take a typed copy.
        allocate (net%items(size(layers)))

        ! Element-wise `source=` copy: each `layer` is a scalar polymorphic
        ! allocation, so it is created with the DYNAMIC type of its source
        ! element and deep-copied. That is what preserves the concrete layer
        ! kind (e.g. `DenseLayer`) and lets different slots hold different
        ! types — a whole-array assignment could never express this.
        do i = 1, size(layers)
            allocate (net%items(i)%layer, source = layers(i))
        end do
    end subroutine network_init

    function network_forward(self, x) result(y)
        !! Evaluate the whole layer stack on a single input vector.
        !!
        !! The layer shapes are validated once, before any arithmetic, so a
        !! mismatch is reported instead of being computed on: the check
        !! compares the input vector length with layer 1's `input_size` and,
        !! for every consecutive pair, layer *i-1*'s `output_size` with layer
        !! *i*'s `input_size`. Only then are the layers chained, the output
        !! of layer *i* becoming the input of layer *i+1*; the result is the
        !! output of the last layer (length `output_size` of that layer).
        !!
        !! Not `pure`: the fail-fast path composes a diagnostic and aborts,
        !! and neither internal writes nor `error stop` are permitted in a
        !! pure subprogram. This is the documented error-model exception
        !! described in the module comment — see `network_fail`.
        class(Network), intent(in) :: self  !! Network whose layers are chained
        real(real64), intent(in) :: x(:)    !! Input vector (length = layer 1 input_size)
        real(real64), allocatable :: y(:)   !! Last layer output (length = its output_size)

        integer :: i  ! Index over the layer stack

        call network_check_shapes(self, size(x))

        y = self%items(1)%layer%forward(x)
        do i = 2, size(self%items)
            ! `y` on the right-hand side is consumed by the call before the
            ! assignment re-allocates it: the allocatable function result is
            ! a separate temporary, so there is no overlap.
            y = self%items(i)%layer%forward(y)
        end do
    end function network_forward

    pure function network_parameter_count(self) result(n)
        !! Return the total number of trainable parameters in the network.
        !!
        !! Sums the `parameter_count` binding over every layer, so the
        !! driver can size flat gradient and optimizer-state buffers without
        !! knowing the layer kinds. An uninitialized (no storage) or empty
        !! (zero layers) network contributes nothing and therefore returns
        !! 0 rather than failing. Pure: the bindings it dispatches to are
        !! declared pure, and it neither allocates nor writes any state.
        class(Network), intent(in) :: self  !! Network to query
        integer :: n                        !! Total trainable parameters over all layers

        integer :: i  ! Index over the layer stack

        n = 0
        if (.not. allocated(self%items)) return

        do i = 1, size(self%items)
            n = n + self%items(i)%layer%parameter_count()
        end do
    end function network_parameter_count

    subroutine network_backward(net, x, y_true, loss_fn, grads)
        !! Differentiate `net` on one example, filling one gradient per layer.
        !!
        !! Runs the forward pass to obtain the prediction, seeds the output
        !! gradient with `loss_fn%gradient(y_pred, y_true)` (the `dL/dy_pred`
        !! of the loss) and then walks the stack in reverse, calling each
        !! layer's `backward` binding and storing its `dL/dW` / `dL/db` in
        !! `grads(i)`. The chain `delta_in` returned by layer *i* is the
        !! `delta_out` handed to layer *i-1*, which is the whole of
        !! backpropagation (`docs/NEURAL_NETWORK_THEORY.md` section 3.3).
        !!
        !! `grads` is ordered input -> output, i.e. `grads(1)` belongs to the
        !! first layer, so the caller can pair entries with layers positionally
        !! (the same order `network_init` takes). Each entry is allocated to
        !! that layer's dimensions (`n_out x n_in` for the weights, `n_out`
        !! for the bias) before the layer fills it.
        !!
        !! The network is NOT mutated: this routine computes gradients, it does
        !! not apply them. Applying them is the optimizer's job
        !! (`mOptimizers`) in the training-loop feature, which is exactly the
        !! "forward/backward pure, optimizer mutates" split.
        !!
        !! Scope is a single example; batch aggregation (summing the per
        !! example gradients of a mini-batch) belongs to the training loop.
        !!
        !! Not `pure`: it allocates, and its fail-fast paths compose a
        !! diagnostic and abort (see `network_fail`). An uninitialized network
        !! is rejected; an *empty* network (zero layers) is not — it has no
        !! parameters to differentiate, so it yields a zero-length `grads`,
        !! consistent with `network_parameter_count` returning 0 for it.
        !!
        !! The loss dummy is named `loss_fn`, not `loss`: a dummy argument
        !! name identical (ignoring case) to an imported derived-type name
        !! (`Loss` here) breaks gfortran's type resolution (see the module
        !! comment); the argument position, type and intent are unchanged, so
        !! positional callers are unaffected.
        class(Network), intent(in) :: net       !! Network to differentiate
        real(real64), intent(in) :: x(:)        !! One input example (length = layer 1 input_size)
        real(real64), intent(in) :: y_true(:)   !! Target for that example
        class(Loss), intent(in) :: loss_fn      !! Loss supplying the seed gradient dL/dy_pred
        type(LayerGradient), allocatable, intent(out) :: grads(:)  !! Per layer, input -> output

        integer :: n_layers                     ! Number of layers in the stack
        integer :: i                            ! Index over the layer stack
        real(real64), allocatable :: a(:)       ! Running activation: input of the next layer
        real(real64), allocatable :: delta(:)   ! Upstream gradient dL/da, walked backwards
        real(real64), allocatable :: delta_in(:)     ! dL/d(input) of the layer being processed
        type(LayerCache), allocatable :: cache(:)    ! Per-layer input cache (a_prev)
        character(len=msg_len) :: msg           ! Composed diagnostic for the fail-fast abort

        if (.not. allocated(net%items)) &
            call network_fail('network_backward called on an uninitialized '&
                // 'network (no layer storage)')

        n_layers = size(net%items)

        if (n_layers == 0) then
            ! No layers means no parameters: an empty gradient list, not an error.
            allocate (grads(0))
            return
        end if

        ! Validate the stack (and the input vector length) before any gradient
        ! arithmetic, exactly as the forward pass does.
        call network_check_shapes(net, size(x))

        ! The target must match what the network actually outputs; a
        ! wrong-length target would otherwise surface deep inside the loss.
        if (size(y_true) /= net%items(n_layers)%layer%output_size()) then
            write (msg, '(A,I0,A,I0,A)') &
                'the target vector has ', size(y_true), ' entries, but the network outputs ', &
                net%items(n_layers)%layer%output_size(), ' values.'
            call network_fail(msg)
        end if

        allocate (cache(n_layers))
        allocate (grads(n_layers))

        ! Forward pass, caching each layer's input (the `a_prev` its weight
        ! gradient needs) and sizing that layer's gradient components from the
        ! dimensions the layer declares.
        a = x
        do i = 1, n_layers
            cache(i)%input = a
            allocate (grads(i)%d_weights(net%items(i)%layer%output_size(), &
                                         net%items(i)%layer%input_size()))
            allocate (grads(i)%d_bias(net%items(i)%layer%output_size()))
            a = net%items(i)%layer%forward(a)
        end do

        ! Seed the backward walk with the loss gradient at the output layer;
        ! `delta` then carries dL/da of the layer currently being processed.
        delta = loss_fn%gradient(a, y_true)

        do i = n_layers, 1, -1
            ! delta_in is a single scratch buffer reused across layers: the
            ! deallocate keeps the re-allocation legal under -fcheck=all,
            ! where allocating an already-allocated allocatable aborts.
            if (allocated(delta_in)) deallocate(delta_in)
            allocate (delta_in(net%items(i)%layer%input_size()))
            call net%items(i)%layer%backward(cache(i)%input, delta, &
                grads(i)%d_weights, grads(i)%d_bias, delta_in)
            if (i > 1) delta = delta_in
        end do
    end subroutine network_backward

    pure function layer_gradient_weights(self) result(w)
        !! Return a copy of this layer's weight gradient dL/dW.
        !!
        !! The components of `LayerGradient` are private, so the gradients are
        !! read through accessors. The copy keeps the container's storage
        !! private while still letting the training loop (or a test) hand the
        !! matrix to an optimizer; pure, since it only reads and allocates its
        !! result.
        class(LayerGradient), intent(in) :: self  !! The gradient container to read
        real(real64), allocatable :: w(:, :)      !! Copy of dL/dW (n_out x n_in)

        w = self%d_weights
    end function layer_gradient_weights

    pure function layer_gradient_bias(self) result(b)
        !! Return a copy of this layer's bias gradient dL/db.
        !!
        !! Same rationale as `layer_gradient_weights`: private components read
        !! through a pure copying accessor.
        class(LayerGradient), intent(in) :: self  !! The gradient container to read
        real(real64), allocatable :: b(:)         !! Copy of dL/db (n_out)

        b = self%d_bias
    end function layer_gradient_bias

    subroutine network_check_shapes(self, input_size)
        !! Fail fast unless `self` can map a vector of `input_size` entries.
        !!
        !! Three checks, in order of how they are hit: the network must hold
        !! layers at all; the incoming vector must match layer 1's
        !! `input_size`; and each consecutive pair must agree, i.e.
        !! `output_size` of layer *i-1* equals `input_size` of layer *i*.
        !! Each failing case composes a message naming the offending
        !! position and hands it to `network_fail`. Messages are worded
        !! context-neutrally ("network called on ...") because both
        !! `network_forward` and `network_backward` reach this routine.
        !!
        !! Not `pure` for the same reason as `network_forward`: it aborts.
        !! Checking the declared widths (not the runtime vector contents) is
        !! what makes this cheap enough to run on every forward pass.
        class(Network), intent(in) :: self  !! Network to validate
        integer, intent(in) :: input_size   !! Length of the vector about to be pushed through

        integer :: i  ! Index over the layer stack
        character(len=msg_len) :: msg  ! Composed diagnostic for the fail-fast abort

        if (.not. allocated(self%items)) then
            call network_fail('network called on an uninitialized network (no layer storage)')
            return
        end if

        if (size(self%items) == 0) then
            call network_fail('network called on an empty network (zero layers)')
            return
        end if

        if (input_size /= self%items(1)%layer%input_size()) then
            write (msg, '(A,I0,A,I0,A)') &
                'layer 1 expects ', self%items(1)%layer%input_size(), &
                ' inputs, but the input vector has ', input_size, ' entries.'
            call network_fail(msg)
            return
        end if

        do i = 2, size(self%items)
            if (self%items(i - 1)%layer%output_size() /= self%items(i)%layer%input_size()) then
                write (msg, '(A,I0,A,I0,A,I0,A,I0,A)') &
                    'layer ', i - 1, ' outputs ', self%items(i - 1)%layer%output_size(), &
                    ' values, but layer ', i, ' expects ', self%items(i)%layer%input_size(), &
                    ' inputs.'
                call network_fail(msg)
                return
            end if
        end do
    end subroutine network_check_shapes

    subroutine network_fail(detail)
        !! Report a fatal network misuse on the error unit and terminate.
        !!
        !! `error stop` inside a library is normally forbidden (it would kill
        !! a host process, see `docs/memory/API_DESIGN.md` section 6, which
        !! prescribes `ierr` status codes instead). This routine is the one
        !! deliberate exception in the code base: the Network Container
        !! feature requires fail-fast behaviour with a clear message for
        !! shape errors, Fortran has no exceptions to catch, and a mismatched
        !! stack has no sane value to return. The message goes to the error
        !! unit (unit 0, stderr) so it stays separated from program output,
        !! and the stop code is 1 to match the project's failure convention.
        !! Replaced by the status-code model when training lands.
        character(len=*), intent(in) :: detail  !! Text describing the offending case

        write (unit=0, fmt='(A)') 'mNetwork error: '//trim(detail)
        error stop 1
    end subroutine network_fail

end module mNetwork
