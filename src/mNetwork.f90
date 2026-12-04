! AI Generated
module mNetwork
    !! Ordered container of neural network layers with a chained forward pass.
    !!
    !! This module provides the public `Network` type: an ordered stack of
    !! polymorphic `AbstractLayer` objects that maps one input vector to one
    !! output vector by feeding the result of layer *i* into layer *i+1*. It
    !! is the container the later features (backpropagation, losses, training
    !! loop) build on, so it stays deliberately generic: it only ever talks
    !! to its layers through the `forward`, `input_size`, `output_size` and
    !! `parameter_count` bindings of `AbstractLayer`, never through a
    !! concrete layer type.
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
    !! @author Fortran-Neural-Network project
    !! @version 0.5.0
    !! @license MIT

    use, intrinsic :: iso_fortran_env, only: real64

    use mAbstractLayer, only: AbstractLayer

    implicit none

    private

    public :: Network
    public :: network_init

    ! Capacity (characters) of the composed shape diagnostics: two layer
    ! indices plus the surrounding text, so no magic length appears in the
    ! internal writes that build the fail-fast messages.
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

    subroutine network_check_shapes(self, input_size)
        !! Fail fast unless `self` can map a vector of `input_size` entries.
        !!
        !! Three checks, in order of how they are hit: the network must hold
        !! layers at all; the incoming vector must match layer 1's
        !! `input_size`; and each consecutive pair must agree, i.e.
        !! `output_size` of layer *i-1* equals `input_size` of layer *i*.
        !! Each failing case composes a message naming the offending
        !! position and hands it to `network_fail`.
        !!
        !! Not `pure` for the same reason as `network_forward`: it aborts.
        !! Checking the declared widths (not the runtime vector contents) is
        !! what makes this cheap enough to run on every forward pass.
        class(Network), intent(in) :: self  !! Network to validate
        integer, intent(in) :: input_size   !! Length of the vector about to be pushed through

        integer :: i  ! Index over the layer stack
        character(len=msg_len) :: msg  ! Composed diagnostic for the fail-fast abort

        if (.not. allocated(self%items)) then
            call network_fail('forward called on an uninitialized network (no layer storage)')
            return
        end if

        if (size(self%items) == 0) then
            call network_fail('forward called on an empty network (zero layers)')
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
