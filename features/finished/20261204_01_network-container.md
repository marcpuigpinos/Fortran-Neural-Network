> **AI Assisted**
> Status: finished
> Branch: feature/network-container
> Merge commit: 7a478b8c5ccc5fa3367b9501961974a0fe248189

# Network Container

Implement, test and document the first version of the network module. This
module must provide a `Network` derived type that holds an ordered stack of
layers (polymorphic references to `AbstractLayer`) and can perform a forward
pass through the whole stack. This is the container that later features
(backpropagation, losses, training loop) will build upon, so the design must
stay generic over layer types.

My suggestion of the structure is something like that:

```
src/
  |
  +--- mNetwork.f90
```

```fortran
module mNetwork
    use mAbstractLayer, only: AbstractLayer

    public :: Network
    public :: network_init

    type :: Network
        class(AbstractLayer), allocatable :: layers(:)
    contains
        procedure :: forward => network_forward
        procedure :: parameter_count => network_parameter_count
    end type Network
end module mNetwork
```

Required behaviour:

- **Construction** — a public `network_init` constructor that builds a
  `Network` from an ordered list of layers. The layers must be *copied* into
  the network (owning semantics, no aliasing of the caller's objects), and
  repeated init on the same variable must be safe (mirrors `dense_init`).
- **Forward pass** — `network_forward(net, x)` chains the layers: the output
  of layer *i* is the input of layer *i+1*. If the dimensions of two
  consecutive layers are incompatible (using `output_size` of the previous
  layer against the input size of the next), the program must fail fast with
  a clear error message.
- **Parameter count** — `network_parameter_count(net)` returns the total over
  all layers. An empty network has zero parameters.
- **Entry point** — re-export `Network` (and `network_init`) from
  `mFortranNeuralNetwork`.

Out of scope for this feature (future features): backpropagation, gradient
storage, loss functions and the training loop.

Implement, test and document. Tests should cover at least: construction with
multiple `DenseLayer`s, forward pass with known values through a two-dense-layer
stack, dimension-mismatch failure, parameter counting (including the empty
network), and that the entry point exposes the new API.

## Progress
- 2026-12-04: v0.5.0 committed on feature/network-container (0dc32ee) — Delivered the Network container (mNetwork: owning deep-copy layer stack via private NetworkLayer wrapper, network_init/forward/parameter_count with fail-fast shape validation, input_size binding added to AbstractLayer, entry-point re-export). Full test suite 24/24 PASS.
- 2026-12-05: merged into main (7a478b8c5ccc5fa3367b9501961974a0fe248189); branch deleted.
