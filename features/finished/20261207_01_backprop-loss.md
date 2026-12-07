> **AI Assisted**
> Status: finished
> Branch: feature/backprop-loss
> Merge commit: 4f489b3a80a11b960bdd08565acd4f76546c506f

# Backpropagation and Loss Functions

This is the training pillar that sits between the `Network` container
(v0.5.0) and the training loop (a later feature): it delivers the machinery
that produces **parameter gradients** for a given example and loss, without
yet driving an optimization loop.

Three deliverables:

1. A **loss hierarchy** (module `mLosses` in `src/losses.f90`): an abstract
   `Loss` base with the same value/derivative pairing pattern as `mActivations`
   (`fn`/`deriv`), plus the first concrete loss, `MSELoss`.
2. **Backward capability in the layer hierarchy**: a deferred `backward`
   binding on `AbstractLayer`, implemented by `DenseLayer`, which gains an
   **optional owned activation** so the chain rule can run through
   non-linear layers.
3. A **network-level backward driver** `network_backward` in `mNetwork` that
   seeds the output gradient from the loss and walks the stack in reverse,
   producing per-layer `dW`/`db` gradients as an allocatable array of the
   public `LayerGradient` container.

Conceptual derivations: `docs/NEURAL_NETWORK_THEORY.md` §3.1–3.4.
Implementation patterns (incl. gradient checking):
`.github/skills/neural-networks/SKILL.md`.

Suggested structure:

```
src/
  |
  +--- losses.f90          NEW  module mLosses: abstract Loss + MSELoss
  +--- mAbstractLayer.f90  MOD  + deferred backward binding
  +--- mDenseLayer.f90     MOD  backward implementation, optional activation
  +--- mNetwork.f90        MOD  network_backward driver + LayerGradient type
```

## Required behaviour

- **Loss hierarchy** — abstract `Loss` with two deferred **pure** bindings,
  mirroring the `Activation` `fn`/`deriv` pairing:
  `value(self, y_pred, y_true) result(loss)` (scalar `real64`) and
  `gradient(self, y_pred, y_true) result(dL)` (same shape as `y_pred`, the
  seed `dL/dy_pred` for backprop). Concrete `MSELoss`, plain mean squared
  error: `L = mean((y_pred - y_true)^2)` with
  `dL/dy_pred = 2*(y_pred - y_true)/n`. Shape mismatch between `y_pred` and
  `y_true` fails fast with a clear message, consistent with the documented
  `mNetwork` exception until the error-model feature lands.
- **Optional activation on `DenseLayer`** — a new owning component
  `class(Activation), allocatable :: activation`, set through a new optional
  argument of `dense_init` (`class(Activation), intent(in), optional`),
  filled by `allocate(..., source=)` (owning deep copy, same semantics as
  `network_init`). The optional argument keeps `dense_init` source-compatible
  with existing callers. When unallocated the layer is a pure affine
  transform (identity activation), so all existing behaviour and tests stay
  valid.
- **Deferred `backward` binding** on `AbstractLayer`, implemented by
  `DenseLayer`. Single-example scope; batch aggregation belongs to the
  training loop:

  ```fortran
  subroutine layer_backward(self, a_prev, delta_out, d_w, d_b, delta_in)
      !! One backward step: given the input a_prev and the upstream gradient
      !! delta_out = dL/d(activated output), fill dL/dW, dL/db and return
      !! delta_in = dL/d(input) for the previous layer.
      class(AbstractLayer), intent(in) :: self
      real(real64), intent(in)  :: a_prev(:)    !! Layer input (x for layer 1)
      real(real64), intent(in)  :: delta_out(:) !! Upstream gradient dL/da_i
      real(real64), intent(out) :: d_w(:,:)     !! dL/dW  (n_out x n_in)
      real(real64), intent(out) :: d_b(:)       !! dL/db  (n_out)
      real(real64), intent(out) :: delta_in(:)  !! dL/d(input), chains on
  end subroutine layer_backward
  ```

  `DenseLayer` implementation: `z = W*a_prev + b`; `a = activation%fn(z)` (or
  `z` when no activation); `delta_z = delta_out * activation%deriv(z)`
  (element-wise); `d_w = outer(delta_z, a_prev)`; `d_b = delta_z`;
  `delta_in = matmul(W', delta_z)`. Stays **pure** (reads + writes to
  `intent(out)` dummies only), preserving the "forward/backward pure,
  optimizer mutates" separation. Note: adding a deferred binding changes the
  `AbstractLayer` contract — `DenseLayer` is the only extension in-tree, so
  the blast radius is contained.
- **Gradient container** — a small public type in `mNetwork` (exported from
  the module, not yet through the umbrella):

  ```fortran
  type :: LayerGradient
      private
      real(real64), allocatable :: d_weights(:,:)  !! dL/dW (n_out x n_in)
      real(real64), allocatable :: d_bias(:)       !! dL/db (n_out)
  end type LayerGradient
  ```

- **Network backward driver** — `network_backward(net, x, y_true, loss,
  grads)`: runs the forward pass to obtain predictions, seeds `delta_out`
  with `loss%gradient(y_pred, y_true)` at the output layer, then walks the
  stack in reverse calling each layer's `backward`, filling `grads` — an
  `allocatable` array of `LayerGradient`, one entry per layer, ordered
  input -> output. Signature sketch:

  ```fortran
  subroutine network_backward(net, x, y_true, loss, grads)
      class(Network), intent(in) :: net   !! Network to differentiate
      real(real64), intent(in) :: x(:)    !! One input example
      real(real64), intent(in) :: y_true(:)           !! Target for that example
      class(Loss), intent(in) :: loss     !! Loss supplying the seed gradient
      type(LayerGradient), allocatable, intent(out) :: grads(:)  !! Per layer
  end subroutine network_backward
  ```

  The network is **not mutated**: gradients are computed, not applied (the
  optimizer applies them in the training-loop feature).
- **Entry point** — no new re-exports through `mFortranNeuralNetwork` in this
  feature: losses and gradients become user-facing together with `train` and
  the typed kind constants (`LOSS_*`) in a later feature.

## Tests

- `MSELoss` `value` and `gradient` on known values; gradient verified
  against finite differences of `value` (gradient checking).
- `DenseLayer%backward` gradient check (analytic `d_w`/`d_b` vs numeric
  derivatives of `forward`), **with and without** an attached activation;
  plus `dense_init` with and without the optional activation argument
  (source-compatibility of existing callers).
- Hand-computed two-layer network backward (tiny shapes, e.g. 2→1→1) against
  closed-form expected `grads` entries.
- Shape-mismatch fail-fast cases (loss with mismatched `y_pred`/`y_true`;
  driver called with a wrong-length target).
- Empty-network backward behaviour: zero-length `grads`, consistent with the
  empty-network `parameter_count` = 0 precedent.

## Out of scope (later features)

Training loop (`net%train`: epochs, mini-batching, optimizer wiring),
CrossEntropy and further losses, further activations (tanh, softmax, linear),
momentum/Adam optimizers, random weight initialization (Xavier/He),
`save`/`load` persistence, the `ierr`/`last_error`/kind-constant error model,
batched (multi-sample) backward in a single call.

## Progress
- 2026-12-07: v0.6.0 committed on feature/backprop-loss (0181891) — Delivered the backpropagation and loss pillar: module `mLosses` (abstract `Loss` with deferred pure `value`/`gradient` bindings plus concrete `MSELoss`), a deferred `backward` binding on `AbstractLayer` implemented by `DenseLayer` (which gains an optional owned activation via `dense_init`), the `LayerGradient` container and the `network_backward` driver in `mNetwork` that seeds the output gradient from the loss and walks the stack in reverse, producing per-layer `dW`/`db` gradients without mutating the network.
- 2026-12-07: merged into main (4f489b3a80a11b960bdd08565acd4f76546c506f); branch deleted.