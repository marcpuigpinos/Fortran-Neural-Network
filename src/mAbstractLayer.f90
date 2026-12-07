! AI Generated
module mAbstractLayer
    !! Abstract base type for all neural network layers.
    !!
    !! This internal module defines the layer abstraction prescribed by
    !! `docs/memory/API_DESIGN.md` (section 3): an abstract `AbstractLayer`
    !! base with deferred `forward`, `backward`, `input_size`, `output_size`,
    !! and `parameter_count` bindings. Concrete layer types (starting with
    !! `DenseLayer` in `mDenseLayer`) extend this base and supply the
    !! implementations.
    !!
    !! `input_size` was added when the `Network` container (`mNetwork`)
    !! landed: verifying that layer *i* can feed layer *i+1* needs the input
    !! width of the consumer, which `output_size` alone cannot answer. Without
    !! it, a mismatch could only surface by letting a concrete `forward` fail
    !! — not fail-fast. The binding is deferred on purpose so every new layer
    !! kind must state, at compile time, the width it consumes.
    !!
    !! The `parameter_count` binding lets the driver size flat gradient
    !! buffers without knowing layer internals.
    !!
    !! The `backward` binding was added by the backpropagation/loss feature
    !! (`features/20261207_01_backprop-loss.md`): a layer that knows how to
    !! transform an upstream gradient is the piece the network driver chains,
    !! so the chain rule stays with the layers that own the parameters (see
    !! `docs/NEURAL_NETWORK_THEORY.md` section 3.3). It is deferred like the
    !! rest, so every layer kind must state — at compile time — how it
    !! differentiates itself. Single-example scope: batch aggregation belongs
    !! to the training loop.
    !!
    !! Design note (allocatable result): the abstract `forward` interface
    !! cannot fix the output length from the base type alone (only the
    !! concrete implementation knows `n_out`), so the result is declared
    !! `allocatable`. Concrete implementations allocate the correct size;
    !! callers receive the right dimension automatically.
    !!
    !! The module deliberately depends on nothing but `iso_fortran_env`:
    !! it must compile independently and carries no activation or weight
    !! logic of its own.
    !!
    !! @author Fortran-Neural-Network project
    !! @version 0.6.0
    !! @license MIT

    use, intrinsic :: iso_fortran_env, only: real64

    implicit none

    private

    public :: AbstractLayer

    !! Abstract base for all neural network layer kinds.
    !!
    !! A concrete extension supplies five deferred bindings: `forward`
    !! (pure evaluation of the layer's output for a single input vector),
    !! `backward` (one backward step of the chain rule), `input_size` (the
    !! input dimension this layer consumes), `output_size` (the output
    !! dimension this layer produces), and `parameter_count` (total trainable
    !! scalars: weights plus biases). The base holds no state; all shape and
    !! parameter data live in the concrete extensions.
    type, abstract :: AbstractLayer
    contains
        procedure(layer_forward_interface), deferred :: forward              !! Evaluate the layer
        procedure(layer_backward_interface), deferred :: backward            !! One backward step
        procedure(layer_input_size_interface), deferred :: input_size    !! Query input dimension
        procedure(layer_output_size_interface), deferred :: output_size  !! Query output dimension
        procedure(layer_param_count_interface), deferred :: parameter_count  !! Count parameters
    end type AbstractLayer

    !! Contract for a pure forward pass through a layer (see `AbstractLayer%forward`).
    !!
    !! Declared after `AbstractLayer` so its `class(AbstractLayer)` dummy
    !! resolves; the reference to this interface in the type-binding above
    !! is an allowed forward reference for a type-bound procedure (same
    !! pattern used in `mActivations` and `mOptimizers`).
    !!
    !! The result is allocatable because the abstract interface cannot
    !! determine the output length from its arguments alone — only the
    !! concrete implementation knows `n_out`.
    abstract interface
        pure function layer_forward_interface(self, x) result(y)
            !! Produce the layer output for input vector `x`.
            import :: AbstractLayer, real64
            implicit none
            class(AbstractLayer), intent(in) :: self  !! The layer to evaluate
            real(real64), intent(in) :: x(:)  !! Input vector (length = layer input dim)
            real(real64), allocatable :: y(:)         !! Output vector of length output_size(self)
        end function layer_forward_interface
    end interface

    !! Contract for one backward step through a layer
    !! (see `AbstractLayer%backward`).
    !!
    !! Declared after `AbstractLayer` for the same forward-reference reason
    !! as `layer_forward_interface`. The step is given the layer's input
    !! `a_prev` (needed for the weight-gradient outer product) and the
    !! upstream gradient `delta_out = dL/d(activated output)`; it returns
    !! the parameter gradients `dL/dW`, `dL/db` and the gradient that chains
    !! on to the previous layer, `delta_in = dL/d(input)`.
    !!
    !! It is declared `pure`: a backward step only reads its arguments and
    !! writes the `intent(out)` gradients, which keeps the library's
    !! "forward/backward pure, optimizer mutates" separation intact (see
    !! `mOptimizers`). The output dummies are assumed-shape, so the caller
    !! allocates them to the layer's dimensions before the call — the same
    !! caller-side sizing `parameter_count` exists for.
    abstract interface
        pure subroutine layer_backward_interface(self, a_prev, delta_out, d_w, d_b, delta_in)
            !! One backward step: fill dL/dW, dL/db and the chained input gradient.
            import :: AbstractLayer, real64
            implicit none
            class(AbstractLayer), intent(in) :: self           !! The layer differentiated
            real(real64), intent(in) :: a_prev(:)              !! Layer input (x for layer 1)
            real(real64), intent(in) :: delta_out(:)           !! Upstream gradient dL/da_i
            real(real64), intent(out) :: d_w(:, :)             !! dL/dW (n_out x n_in)
            real(real64), intent(out) :: d_b(:)                !! dL/db (n_out)
            real(real64), intent(out) :: delta_in(:)           !! dL/d(input), chains on
        end subroutine layer_backward_interface
    end interface

    !! Contract for querying the input dimension (see `AbstractLayer%input_size`).
    !!
    !! Declared after `AbstractLayer` for the same forward-reference reason
    !! as `layer_forward_interface`. `mNetwork` needs this value to reject,
    !! before any arithmetic, a stack whose consecutive widths disagree (and
    !! an input vector whose length disagrees with layer 1): the failure then
    !! names the offending pair instead of surfacing as a `matmul` shape error
    !! or, without `-fcheck=all`, silent out-of-bounds reads.
    abstract interface
        pure function layer_input_size_interface(self) result(n)
            !! Return the number of inputs this layer requires.
            import :: AbstractLayer
            implicit none
            class(AbstractLayer), intent(in) :: self  !! The layer to query
            integer :: n                              !! Input dimension (n_in), positive
        end function layer_input_size_interface
    end interface

    !! Contract for querying the output dimension (see `AbstractLayer%output_size`).
    !!
    !! Declared after `AbstractLayer` for the same forward-reference reason
    !! as `layer_forward_interface`. The network driver uses this value to
    !! validate layer-to-layer shape compatibility and to allocate caches.
    abstract interface
        pure function layer_output_size_interface(self) result(n)
            !! Return the number of outputs this layer produces.
            import :: AbstractLayer
            implicit none
            class(AbstractLayer), intent(in) :: self  !! The layer to query
            integer :: n                              !! Output dimension (n_out), positive
        end function layer_output_size_interface
    end interface

    !! Contract for counting trainable parameters (see `AbstractLayer%parameter_count`).
    !!
    !! Declared after `AbstractLayer` for the same forward-reference reason.
    !! The network driver calls this to size flat gradient vectors and
    !! optimizer state buffers. For a dense layer the count is
    !! `n_out * n_in + n_out`.
    abstract interface
        pure function layer_param_count_interface(self) result(n)
            !! Return the total number of trainable scalars in the layer.
            import :: AbstractLayer
            implicit none
            class(AbstractLayer), intent(in) :: self  !! The layer to query
            integer :: n                              !! Total trainable parameters, non-negative
        end function layer_param_count_interface
    end interface

end module mAbstractLayer
