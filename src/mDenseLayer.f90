! AI Generated
module mDenseLayer
    !! Dense (fully-connected) neural network layer.
    !!
    !! This internal module defines `DenseLayer`, the first concrete
    !! extension of `AbstractLayer`: it stores a weight matrix
    !! `W(n_out, n_in)` and a bias vector `b(n_out)` and applies the affine
    !! forward pass `y = matmul(W, x) + b`, optionally followed by an owned
    !! `Activation` from `mActivations`. The single-matmul layout (weights as
    !! out x in) is mandated by
    !! `.github/skills/neural-networks/SKILL.md` so the forward is one
    !! `matmul` call and backprop needs no transpose conventions.
    !!
    !! The backward binding (`dense_backward`) implements one step of the
    !! chain rule for this layer (see `docs/NEURAL_NETWORK_THEORY.md`
    !! section 3.3): with the layer input `a_prev` and the upstream gradient
    !! `delta_out` it produces `dW`, `db` and the gradient that chains on to
    !! the previous layer. It stays `pure` — it reads its arguments and writes
    !! the `intent(out)` gradients only — so all mutation in the library stays
    !! in the optimizers (`mOptimizers`).
    !!
    !! Construction is a separate non-pure `dense_init` subroutine because
    !! it allocates; the forward evaluation stays `pure`
    !! (`dense_forward`). Weight initialization is deliberately deferred:
    !! v1 zero-fills the parameters, and the randomized-init feature (with
    !! a seeding strategy per `.github/skills/neural-networks/SKILL.md`)
    !! lands with the optimizer/network integration. The symmetric-zero
    !! caveat of zero-initialized weights (identical neurons, symmetry
    !! never broken by training) is acknowledged in `dense_init` and must
    !! be resolved by that future feature before real training, NOT
    !! silently ignored.
    !!
    !! Design note (open components): `weights`, `bias`, `activation`, `n_in`,
    !! and `n_out` are public components of the public type, mirroring the
    !! pragmatic simplicity of `mActivations` and `mOptimizers` (no getter
    !! ceremony). Tests and the driver read them directly;
    !! construction/resizing goes through `dense_init` so shape invariants
    !! (`size(bias) == n_out`, `shape(W) == [n_out, n_in]`) are established
    !! in one place.
    !!
    !! Design note (owned activation): the activation argument is copied in
    !! with `allocate(..., source=)` — the same owning deep-copy semantics
    !! `network_init` gives the layers — so the layer stays independent of the
    !! object it was built from and its dynamic type survives the copy. The
    !! argument is optional precisely so existing `dense_init(self, n_in, n_out)`
    !! callers keep compiling and keep getting an affine layer; it is named
    !! `act` because a dummy identical (ignoring case) to an imported
    !! derived-type name (`Activation`) breaks gfortran's resolution.
    !!
    !! @author Fortran-Neural-Network project
    !! @version 0.6.0
    !! @license MIT

    use, intrinsic :: iso_fortran_env, only: real64

    use mAbstractLayer, only: AbstractLayer
    use mActivations, only: Activation

    implicit none

    private

    public :: DenseLayer
    public :: dense_init

    !! A dense (fully-connected) layer: y = activation(W*x + b).
    !!
    !! Extends `AbstractLayer`, implementing its deferred bindings
    !! (`forward`, `backward`, `input_size`, `output_size`,
    !! `parameter_count`). The activation is an optional owned component: when
    !! `dense_init` is called without one the layer stays the pure affine
    !! transform `y = W*x + b` (identity activation), which keeps every
    !! pre-existing caller and test valid, and when one is attached the chain
    !! rule runs through it in `backward`.
    type, extends(AbstractLayer) :: DenseLayer
        real(real64), allocatable :: weights(:, :)  !! Weight matrix W (n_out x n_in)
        real(real64), allocatable :: bias(:)        !! Bias vector b (n_out)
        ! Owned deep copy of the activation (see the owned-activation note
        ! above); unallocated means "identity activation", i.e. a pure affine
        ! transform.
        class(Activation), allocatable :: activation  !! Activation applied after the affine step
        integer :: n_in = 0                         !! Input dimension (0 until dense_init)
        integer :: n_out = 0                        !! Output dimension (0 until dense_init)
    contains
        procedure :: forward => dense_forward                !! Affine forward pass
        procedure :: backward => dense_backward              !! One backward step
        procedure :: input_size => dense_input_size          !! Query input dimension
        procedure :: output_size => dense_output_size        !! Query output dimension
        procedure :: parameter_count => dense_parameter_count  !! Count trainable parameters
    end type DenseLayer

contains

    subroutine dense_init(self, n_in, n_out, act)
        !! Allocate and zero-initialize an untrained dense layer.
        !!
        !! Establishes the shape invariants `size(weights, 1) == n_out`,
        !! `size(weights, 2) == n_in`, `size(bias) == n_out`, and records
        !! the dimensions. Allocates, so this routine is not `pure`; all
        !! evaluation-side procedures on `DenseLayer` remain pure.
        !!
        !! `act` is optional: when it is present it is deep-copied into
        !! the owned `self%activation` component with `allocate(..., source=)`,
        !! so the layer keeps its own copy (same ownership semantics as
        !! `network_init`) and applies it after the affine step. When it is
        !! absent the layer is a pure affine transform (identity activation),
        !! which is also why the argument is optional: existing
        !! `dense_init(layer, n_in, n_out)` calls stay source-compatible.
        !! It is named `act`, not `activation`, because a dummy argument name
        !! that is identical (ignoring case) to the imported derived type
        !! `Activation` makes gfortran misresolve the type (see the module
        !! comment); the component itself keeps the name `activation`.
        !!
        !! Both weights and biases are set to zero. Weighted random
        !! initialization (Xavier/He with a stored seed, per
        !! `.github/skills/neural-networks/SKILL.md`) is deferred to a
        !! future feature together with the training driver: zero weights
        !! are fine for unit-testing shapes and forward arithmetic, but
        !! they make every neuron of a trained layer identical (symmetry
        !! never breaks), so real training MUST replace this fill first —
        !! documented here rather than hidden. (With zero weights the layer
        !! still differentiates correctly, but `delta_in` of every layer but
        !! the first is exactly zero, so gradient checking needs non-zero
        !! parameters written by the caller.)
        !!
        !! Calling this routine repeatedly on the same layer is safe: any
        !! existing allocations (weights, bias and activation) are released
        !! first, so re-initializing (or resizing) an already allocated layer
        !! does not abort, and an init without `act` clears a previously
        !! attached one rather than silently keeping it.
        class(DenseLayer), intent(inout) :: self  !! The layer (re)initialized in place
        integer, intent(in) :: n_in               !! Input dimension, positive
        integer, intent(in) :: n_out              !! Output dimension, positive
        class(Activation), intent(in), optional :: act  !! Activation to own (optional)

        class(Activation), allocatable :: copy  ! Temporary deep copy of the activation

        ! Deep-copy the requested activation *before* touching any storage: the
        ! caller may pass `self%activation` back in (a re-init that keeps the
        ! activation attached), and releasing the component first would leave
        ! the aliased source unallocated.
        if (present(act)) allocate(copy, source = act)

        ! Release prior storage so repeated init does not abort on an
        ! already allocated variable under -fcheck=all.
        if (allocated(self%weights)) deallocate(self%weights)
        if (allocated(self%bias)) deallocate(self%bias)
        if (allocated(self%activation)) deallocate(self%activation)

        allocate(self%weights(n_out, n_in))
        allocate(self%bias(n_out))

        ! `source=` on a scalar polymorphic allocation creates the component
        ! with the DYNAMIC type of the source object and deep-copies it, so the
        ! concrete activation kind (ReLU, Sigmoid, ...) is preserved.
        if (present(act)) then
            allocate(self%activation, source = copy)
            deallocate(copy)
        end if

        self%weights = 0.0_real64
        self%bias = 0.0_real64
        self%n_in = n_in
        self%n_out = n_out
    end subroutine dense_init

    pure function dense_forward(self, x) result(y)
        !! Compute the layer output y = activation(matmul(W, x) + b).
        !!
        !! The affine result is the `n_out`-length pre-activation vector to
        !! which the bias is added; when an activation is owned it is applied
        !! element-wise on top, so `forward` and `backward` always agree on
        !! what this layer computes (a finite-difference gradient check of
        !! `backward` against `forward` only closes for that reason). With no
        !! activation the layer is the pure affine `y = W*x + b`.
        !!
        !! The result is allocatable to conform with
        !! `layer_forward_interface` (a purely assumed-shape result is not
        !! permitted for functions in standard Fortran; allocatable lets
        !! each implementation return its own length). Stateless given its
        !! arguments and side-effect-free, hence `pure`.
        !!
        !! The input length must equal `self%n_in`.
        class(DenseLayer), intent(in) :: self  !! This layer (weights, bias and activation applied)
        real(real64), intent(in) :: x(:)       !! Input vector (length must equal self%n_in)
        real(real64), allocatable :: y(:)      !! Output vector (length self%n_out)

        y = matmul(self%weights, x) + self%bias
        if (allocated(self%activation)) y = self%activation%fn(y)
    end function dense_forward

    pure subroutine dense_backward(self, a_prev, delta_out, d_w, d_b, delta_in)
        !! One backward step: dL/dW, dL/db and the gradient chaining on.
        !!
        !! Implements the dense-layer case of the chain rule
        !! (`docs/NEURAL_NETWORK_THEORY.md` section 3.3). Given the input the
        !! layer consumed (`a_prev`, i.e. `x` for layer 1) and the upstream
        !! gradient `delta_out = dL/d(activated output)` it computes
        !!
        !!   z        = W*a_prev + b                (pre-activation)
        !!   delta_z  = delta_out * activation'(z)  (element-wise; identity
        !!                                            when no activation)
        !!   d_w      = outer(delta_z, a_prev)      (n_out x n_in)
        !!   d_b      = delta_z                     (n_out)
        !!   delta_in = W' * delta_z                (n_in)
        !!
        !! `z` is recomputed here rather than cached by the caller: the driver
        !! walks one example at a time and the layer owns its parameters, so
        !! recomputing the `n_out`-vector matmul keeps the binding free of any
        !! cache argument (the cost is one extra matmul per layer).
        !!
        !! Stays `pure`: it reads its `intent(in)` arguments and writes only
        !! the `intent(out)` gradients, never touching `self` — the
        !! "forward/backward pure, optimizer mutates" separation of
        !! `mOptimizers`. The caller owns the shapes (`d_w` is n_out x n_in,
        !! `d_b` and `delta_out` are n_out, `delta_in` is n_in) and is
        !! responsible for validating them, as `network_backward` does.
        class(DenseLayer), intent(in) :: self      !! This layer differentiated
        real(real64), intent(in) :: a_prev(:)      !! Layer input (x for layer 1), length n_in
        real(real64), intent(in) :: delta_out(:)   !! Upstream gradient dL/da_i, length n_out
        real(real64), intent(out) :: d_w(:, :)     !! dL/dW (n_out x n_in)
        real(real64), intent(out) :: d_b(:)        !! dL/db (n_out)
        real(real64), intent(out) :: delta_in(:)   !! dL/d(input), length n_in

        real(real64) :: z(size(self%bias))        ! Pre-activation W*a_prev + b (n_out)
        real(real64) :: delta_z(size(delta_out))  ! dL/dz after the activation factor (n_out)

        ! Pre-activation: the same affine step `dense_forward` performs.
        z = matmul(self%weights, a_prev) + self%bias

        ! Chain through the activation derivative, element-wise. Without an
        ! owned activation the derivative is the identity, so `delta_z` is
        ! simply the upstream gradient (pure affine layer).
        if (allocated(self%activation)) then
            delta_z = delta_out * self%activation%deriv(z)
        else
            delta_z = delta_out
        end if

        ! Weight gradient as an outer product: `spread` broadcasts
        ! `delta_z` along the columns and `a_prev` along the rows, so both
        ! operands have shape (n_out, n_in) and the element-wise product is
        ! exactly delta_z * a_prev'. This avoids a reshape/`matmul` pair that
        ! would obscure the outer-product identity of the formula.
        d_w = spread(delta_z, dim = 2, ncopies = size(a_prev)) &
            * spread(a_prev, dim = 1, ncopies = size(delta_z))

        ! Bias gradient: the loss depends on b only through z, so it is the
        ! error vector itself (a copy, never an alias of `delta_z`).
        d_b = delta_z

        ! Chain on to the previous layer: dL/d(input) = W' * delta_z.
        delta_in = matmul(transpose(self%weights), delta_z)
    end subroutine dense_backward

    pure function dense_input_size(self) result(n)
        !! Return this layer's input dimension (n_in).
        !!
        !! Answers `layer_input_size_interface`: `matmul(self%weights, x)`
        !! requires `size(x) == n_in`, so this is the width a composing
        !! `Network` matches against the previous layer's `output_size` when
        !! it validates the stack.
        class(DenseLayer), intent(in) :: self  !! This layer to query
        integer :: n                           !! Input dimension (n_in); 0 before dense_init

        n = self%n_in
    end function dense_input_size

    pure function dense_output_size(self) result(n)
        !! Return this layer's output dimension (n_out).
        class(DenseLayer), intent(in) :: self  !! This layer to query
        integer :: n                           !! Output dimension (n_out); 0 before dense_init

        n = self%n_out
    end function dense_output_size

    pure function dense_parameter_count(self) result(n)
        !! Return the number of trainable parameters: n_out*n_in + n_out.
        !!
        !! Counts the weight matrix entries plus the bias entries; used by
        !! the future network driver to size flat gradient buffers.
        class(DenseLayer), intent(in) :: self  !! This layer to query
        integer :: n                           !! Total trainable parameters (W entries + b entries)

        n = self%n_out * self%n_in + self%n_out
    end function dense_parameter_count

end module mDenseLayer
