> **AI Generated**

# Architecture

This document describes the module layout of the Fortran Neural Network
library and the public API as currently implemented. It reflects only code
present in the tree; see [`CHANGELOG.md`](CHANGELOG.md) for per-version
changes and [`AGENTS.md`](../AGENTS.md) for the authoritative style rules.

## Overview

As of version **0.6.0** the library consists of a single entry-point module,
augmented by a small version module (`mVersion`) that the build generates
from the `VERSION` file, plus the internal implementation modules of the
planned architecture: `mOptimizers` (optimizer strategies), `mActivations`
(element-wise activation functions), the layer modules `mAbstractLayer`
(abstract layer base) and `mDenseLayer` (fully-connected affine layer), the
**`mNetwork`** container providing the public `Network` type (new in 0.5.0),
and — new in 0.6.0 — **`mLosses`** (loss functions). Since 0.6.0 the layer
hierarchy supports backpropagation: `AbstractLayer` gained a deferred
`backward` binding (implemented by `DenseLayer`, which also gained an
optional owned activation), and `mNetwork` gained the `network_backward`
driver plus the `LayerGradient` container. Since 0.5.0 the entry-point module
re-exports `Network` and
`network_init`, so a consumer can now build and run a forward pass through a
network by `USE`ing only `mFortranNeuralNetwork`; the layer hierarchy itself
(`AbstractLayer`, `DenseLayer`) stays internal behind it. Since 0.4.1
compilation is delegated to **fpm** (the Fortran Package Manager). The overall
repository layout (per `AGENTS.md`) is:

```
src/        Fortran library sources (one module per file)
test/       Standalone test programs, test/test*.f90
docs/       Design docs (this file) and CHANGELOG.md
build/      Generated artifacts (never committed; owned by fpm)
fpm.toml    fpm manifest (library + test auto-discovery)
Makefile    thin front-end: release / debug / test / docs / clean targets
VERSION     semantic version (MAJOR.MINOR.PATCH)
```

The root `Makefile` is a thin front-end: it generates the version module from
`VERSION` and then invokes `fpm` (Fortran Package Manager, see `fpm.toml`),
which drives `gfortran` and owns compilation, module dependency ordering and
the `build/` tree, using fpm's built-in profiles `release` (optimized) and
`debug` (checked: bounds checking plus extra warnings). The project's Fortran
2008 rule (`-std=f2008`) is passed to fpm via `--flag`, as fpm 0.12 has no
manifest key for the language standard. Library sources under `src/` and test
programs under `test/` are discovered automatically by fpm.

## Modules

### `mFortranNeuralNetwork` — library entry point

Defined in `src/fortranNeuralNetwork.f90`. This is the top-level module that
consumers `USE` to reach the library. The entire module is `private` except
for the exports listed below. Since 0.5.0 the module re-exports the `Network`
container (`Network` type and `network_init` constructor) from the internal
`mNetwork` module, so a consumer only ever `USE`s this module.

#### Public API

| Symbol | Kind | Result | Description |
|---|---|---|---|
| `get_version()` | `pure function` | `character(len=:), allocatable` | Returns the current library version string. |
| `Network` | `type` (re-exported from `mNetwork`) | — | Ordered stack of layers with a chained forward pass; see [`mNetwork`](#mnetwork--ordered-layer-container-public). |
| `network_init(net, layers)` | `module subroutine` (re-exported from `mNetwork`) | — | Builds a `Network` as an owning deep copy of an ordered layer list. |

`get_version` is a pure function; aside from allocating the result it has no
side effects and performs no I/O. The returned value is **build-generated**,
not a hand-maintained literal: the `Makefile` front-end derives it from the
`VERSION` file at the repo root and fpm compiles it (see Build-system notes
below). `Network` and `network_init` are re-exported unchanged from `mNetwork`
(`use mNetwork, only: Network, network_init`); the layer types they are built
from (`AbstractLayer`, `DenseLayer`) are deliberately **not** re-exported —
only the network type crosses the umbrella boundary. Since 0.6.0 the loss
module (`mLosses`) and the backward driver (`LayerGradient`,
`network_backward`) are likewise exported from `mNetwork` but **not**
re-exported through the umbrella: they become user-facing through it together
with the training loop and the typed loss constants in a later feature.

#### Version source (`mVersion`)

`mFortranNeuralNetwork` itself holds no version literal; `get_version` simply
returns the `library_version` parameter `USE`d from the generated `mVersion`
module (`src/mVersion.f90`), which the `Makefile` front-end recreates whenever
`VERSION` changes and fpm then compiles into the library:

| Symbol | Kind | Origin | Description |
|---|---|---|---|
| `mVersion::library_version` | `public` named constant, `character(len=*)` | Generated at build time from `VERSION` into `src/mVersion.f90` (git-ignored, never edited by hand) so fpm compiles it as part of the library | Single source of truth for the library version string. |

Callers still depend on a runtime query rather than a hard-coded literal; the
constant merely moved from a hand-edited source to a build-generated one.

#### Example

```fortran
use mFortranNeuralNetwork, only: get_version

implicit none

print '(A, 1X, A)', 'library version:', get_version()
```

Building and running a network (the layers themselves come from the internal
`mDenseLayer`; the network is reached through the umbrella module):

```fortran
use mFortranNeuralNetwork, only: Network, network_init
use mDenseLayer, only: DenseLayer, dense_init

implicit none

type(DenseLayer) :: layers(2)
type(Network)    :: net
real(real64), allocatable :: y(:)

call dense_init(layers(1), n_in = 2, n_out = 3)
call dense_init(layers(2), n_in = 3, n_out = 1)

call network_init(net, layers)          ! ordered: input -> output
y = net%forward([2.0_real64, 5.0_real64])  ! length 1 (last layer output)
print '(I0, A)', net%parameter_count(), ' trainable parameters'
```

`network_init`'s `layers` argument is `class(AbstractLayer), intent(in) ::
layers(:)`, so a concrete `DenseLayer` array (as above) passes polymorphically;
`AbstractLayer` itself need not be named by the caller.

#### Naming

`AGENTS.md` no longer requires the file name to match the module name and uses
the `m` + `PascalCase` module convention, so `fortranNeuralNetwork.f90`
defining `mFortranNeuralNetwork` is the standard naming (no exception
required).

### `mOptimizers` — parameter-update strategies (internal)

Defined in `src/optimizers.f90` (version **0.1.0**). This is the first
internal module of the architecture planned in
[`memory/API_DESIGN.md`](memory/API_DESIGN.md) to land. It is **not**
currently re-exported through `mFortranNeuralNetwork`: no `Network` type
exists yet, so today it is consumed directly (by the tests below) and will be
wired into the umbrella module when the network layer arrives. The module
depends on nothing but `iso_fortran_env` (`real64`), so it compiles
independently of the not-yet-written `mLayer`/`mNetwork`.

The design follows the "separate update pass" pattern: forward and backward
passes stay pure, and only the optimizer mutates parameters.

#### Public API

| Symbol | Kind | Description |
|---|---|---|
| `Optimizer` | `abstract type` | Base for parameter-update strategies. Single deferred binding `update(self, weights, bias, d_weights, d_bias, learning_rate)`, applying one in-place step for one layer's parameters `W(n_out, n_in)` / `b(n_out)`. The base carries no state; stateful strategies add components in their own extension. |
| `GradientDescent` | `type, extends(Optimizer)` | Plain gradient descent: `W = W - lr*dW`, `b = b - lr*db`. Batch-agnostic — full-batch GD for whole-set gradients, SGD for mini-batch gradients. Named `GradientDescent` (not `SGD`) per the human's feature note; momentum/Adam deferred per `API_DESIGN.md` §11. |

| Binding | Arguments | Notes |
|---|---|---|
| `update` | `class(Optimizer), intent(inout) :: self`; `real(real64), intent(inout) :: weights(:,:)`, `bias(:)`; `real(real64), intent(in) :: d_weights(:,:)`, `d_bias(:)`; `real(real64), intent(in) :: learning_rate` | Mutates `weights`/`bias` in place; never writes through the gradients. Not `pure` by design — mutation is isolated here. |

### `mActivations` — element-wise activations (internal)

Defined in `src/activations.f90` (version **0.2.0**). This is the second
internal module of the architecture planned in
[`memory/API_DESIGN.md`](memory/API_DESIGN.md) (section 3) to land. Like
`mOptimizers` it is **not** currently re-exported through
`mFortranNeuralNetwork`: no `Network`/`Layer` type exists yet, so today it is
consumed directly (by the tests below) and will be wired into the umbrella
module when the network layer arrives. It depends on nothing but
`iso_fortran_env` (`real64`), so it compiles independently of the
not-yet-written `mLayer`/`mNetwork`. The planned `ACT_*` dispatch-kind
constants were deferred to that feature, parallel to how `OPT_SGD` was left
out of `mOptimizers`.

The design follows the activation/derivative pairing: forward and backward
passes stay pure, and each activation supplies both its value and its
derivative with respect to the pre-activation `z`.

#### Public API

| Symbol | Kind | Description |
|---|---|---|
| `Activation` | `abstract type` | Base for element-wise activations. Two deferred bindings `fn(self, z)` (the value `a = f(z)`) and `deriv(self, z)` (the derivative `d = df/dz`), both applied element-wise to a 1-D `real(real64)` array `z(:)` and returning a same-shape array. Both are `pure`; the base carries no state. Further activations (tanh, softmax, linear) are planned as extensions in a later feature. |
| `ReLU` | `type, extends(Activation)` | Rectified Linear Unit: `a = max(0, z)`; derivative `1` for `z > 0` else `0`, with the documented convention `deriv(0) = 0` at the kink. |
| `Sigmoid` | `type, extends(Activation)` | Logistic sigmoid `a = 1/(1 + exp(-z))` in `(0, 1)`, evaluated via a branch-stabilised form (the `z >= 0` branch uses `1/(1+exp(-z))`, the `z < 0` branch `exp(z)/(1+exp(z))`) so the exponential never overflows for any finite `z`. Derivative expressed through the activation value `d = a*(1 - a)`, reusing the stable evaluation. |

| Binding | Arguments | Notes |
|---|---|---|
| `fn` | `class(Activation), intent(in) :: self`; `real(real64), intent(in) :: z(:)`; result `a(size(z))` | Element-wise activation value. `pure`. Not `elemental` by design: the deferred binding's passed-object dummy is polymorphic (`class(Activation)`), which `elemental` forbids, so the formula is applied element-wise in the implementation. |
| `deriv` | `class(Activation), intent(in) :: self`; `real(real64), intent(in) :: z(:)`; result `d(size(z))` | Element-wise derivative w.r.t. the pre-activation `z`, which backpropagation multiplies the upstream gradient by. `pure`. |

### `mLosses` — loss functions (internal)

Defined in `src/losses.f90` (version **0.6.0**). New in 0.6.0 with the
backpropagation/loss feature; it mirrors the `fn`/`deriv` pairing pattern of
`mActivations`: an abstract `Loss` base with deferred `value`/`gradient`
bindings and stateless concrete extensions in the same module. It is **not**
re-exported through `mFortranNeuralNetwork` (nor is it consumed by the
umbrella yet): `mNetwork`'s `network_backward` consumes it for the seed
gradient, and tests/callers reach `MSELoss` directly for now; it becomes
user-facing through the umbrella together with the training loop and the
typed `LOSS_*` constants in a later feature. It depends on nothing but
`iso_fortran_env` (`real64`).

The bindings are stateless — nothing here mutates and no optimizer state
lives in this module — but they are deliberately **not** `pure`: the
`MSELoss` implementations abort inline with `error stop` on a shape mismatch
between `y_pred` and `y_true`, and Fortran forbids `ERROR STOP` inside a pure
procedure. This is the same documented fail-fast exception `mNetwork`
applies, and the `pure` prefix is expected to return with the error-model
feature (status codes instead of aborts). Single-example scope only: batch
aggregation belongs to the training loop.

#### Public API

| Symbol | Kind | Description |
|---|---|---|
| `Loss` | `abstract type` | Base for loss functions. Two deferred bindings `value(self, y_pred, y_true)` (the scalar cost) and `gradient(self, y_pred, y_true)` (the seed `dL/dy_pred`, same shape as `y_pred`). The base carries no state; the abstract interfaces are declared after the type using the same forward-reference pattern as `mActivations`/`mOptimizers`. |
| `MSELoss` | `type, extends(Loss)` | Plain mean squared error: `L = mean((y_pred - y_true)^2)` (no 1/2 factor, so the derivative keeps the 2), with `dL/dy_pred = 2*(y_pred - y_true)/n`. `n == 0` is defined rather than 0/0: `value` returns `0` (never a NaN), `gradient` returns an empty array. Shape mismatch between `y_pred` and `y_true` fails fast with a constant-message `error stop`. |

| Binding | Arguments | Notes |
|---|---|---|
| `value` | `class(Loss), intent(in) :: self`; `real(real64), intent(in) :: y_pred(:)`, `y_true(:)`; result `loss_value` (scalar) | Scalar cost `L(y_pred, y_true)`. Result named `loss_value`, not `loss`: a dummy/result identical (ignoring case) to the imported type `Loss` breaks gfortran's type resolution. Not `pure` (fail-fast `ERROR STOP`; see above). |
| `gradient` | `class(Loss), intent(in) :: self`; `real(real64), intent(in) :: y_pred(:)`, `y_true(:)`; result `dL(size(y_pred))` | Seed gradient `dL/dy_pred` for backpropagation, one entry per prediction. Not `pure`, for the same reason. |

### `mAbstractLayer` — abstract layer base (internal)

Defined in `src/mAbstractLayer.f90` (version **0.6.0**). This is the third
internal module of the architecture planned in
[`memory/API_DESIGN.md`](memory/API_DESIGN.md) (section 3, `AbstractLayer`) to
land. It remains **not** re-exported through `mFortranNeuralNetwork`: since
0.5.0 the `Network` container (`mNetwork`) consumes it as the polymorphic base
of its layer stack, but only `Network`/`network_init` cross the umbrella
boundary — `AbstractLayer` itself is used directly only by `mNetwork`,
`mDenseLayer`, the tests, and (through its bindings) the backward driver. It
depends on nothing but `iso_fortran_env` (`real64`), so it compiles
independently of the modules built on top of it.

The 0.4.0 forward-only design was lifted in 0.6.0: the `backward` deferred
binding landed with the backpropagation/loss feature, so a layer that knows
how to transform an upstream gradient is the piece the network driver chains,
and the chain rule stays with the layers that own the parameters (single-
example scope; batch aggregation belongs to the training loop). The
`parameter_count` binding lets that driver size flat gradient
buffers without knowing layer internals. The `input_size` binding was
added in 0.5.0 alongside the `Network` container: validating that layer *i* can
feed layer *i+1* needs the *input* width of the consumer, which `output_size`
alone cannot answer, so the binding is deferred on purpose — every new layer
kind must state, at compile time, the width it consumes.

#### Public API

| Symbol | Kind | Description |
|---|---|---|
| `AbstractLayer` | `abstract type` | Base for all neural network layer kinds. Five deferred bindings `forward`, `backward`, `input_size`, `output_size` and `parameter_count`, all `pure` (`backward` since 0.6.0). The base carries no state; all shape and parameter data live in the concrete extensions (starting with `DenseLayer` in `mDenseLayer`). Its abstract interfaces are declared after the type using the same forward-reference pattern as `mActivations`/`mOptimizers`. |

| Binding | Arguments | Notes |
|---|---|---|
| `forward` | `class(AbstractLayer), intent(in) :: self`; `real(real64), intent(in) :: x(:)`; result `allocatable y(:)` | Pure evaluation of the layer on a single 1-D input vector. The result is `allocatable` because the abstract interface cannot fix the output length from the base type alone — only the concrete implementation knows `n_out`. |
| `backward` | `class(AbstractLayer), intent(in) :: self`; `real(real64), intent(in) :: a_prev(:)`, `delta_out(:)`; `real(real64), intent(out) :: d_w(:,:)`, `d_b(:)`, `delta_in(:)` | One backward step of the chain rule: given the layer input `a_prev` (`x` for layer 1) and the upstream gradient `delta_out = dL/d(activated output)`, fill `dL/dW` (`n_out x n_in`), `dL/db` (`n_out`) and return `delta_in = dL/d(input)` for the previous layer. Added in 0.6.0; deferred so every layer kind must state at compile time how it differentiates itself. `pure` — the "forward/backward pure, optimizer mutates" split. The caller owns the shapes. |
| `input_size` | `class(AbstractLayer), intent(in) :: self`; result `integer n` | The number of inputs the layer consumes (`n_in`). Added in 0.5.0 so `mNetwork` can reject, before any arithmetic, a stack whose consecutive widths disagree (and an input vector whose length disagrees with layer 1). `pure`. |
| `output_size` | `class(AbstractLayer), intent(in) :: self`; result `integer n` | The number of outputs the layer produces (`n_out`), used to validate layer-to-layer shapes and allocate caches. `pure`. |
| `parameter_count` | `class(AbstractLayer), intent(in) :: self`; result `integer n` | Total trainable scalars (weights plus biases), used by the future driver to size flat gradient/optimizer buffers. For a dense layer this is `n_out * n_in + n_out`. `pure`. |

### `mDenseLayer` — fully-connected affine layer (internal)

Defined in `src/mDenseLayer.f90` (version **0.6.0**). This module provides
`DenseLayer`, the first concrete `extends(AbstractLayer)` type: a
fully-connected layer computing `y = activation(W*x + b)` — affine when no
activation is attached. Like the other
internal layer modules it is **not** re-exported through
`mFortranNeuralNetwork`: since 0.5.0 `Network`/`network_init` are the public
entry to a layer stack, and `DenseLayer` is the concrete layer callers hand to
`network_init` and that `mNetwork` deep-copies, but the type itself is reached
directly (by callers building layers, and by the tests). The module depends on
`iso_fortran_env` (`real64`), `mAbstractLayer` and `mActivations` (the optional
owned activation, since 0.6.0).

The activation is an **optional owned component**: `dense_init` accepts an
optional fourth argument `act` (`class(Activation), intent(in), optional`)
that it deep-copies into the layer with `allocate(..., source=)` — the same
owning semantics `network_init` gives the layers, with the DYNAMIC type
(ReLU, Sigmoid, …) surviving the copy. When `activation` is unallocated the
layer is a pure affine transform (identity activation), which keeps every
pre-0.6.0 caller and test valid; when one is attached, `forward` applies it
after the affine step and `backward` chains the derivative through it. (The
dummy is named `act`, not `activation`, because a dummy identical — ignoring
case — to the imported derived type `Activation` breaks gfortran's type
resolution; the component keeps the name `activation`.)

The backward binding (`dense_backward`, added in 0.6.0) implements one step
of the chain rule for this layer: with `a_prev` and `delta_out` it recomputes
the pre-activation `z = W*a_prev + b`, scales the upstream gradient
element-wise by the activation derivative (`delta_z`), and forms
`d_w = outer(delta_z, a_prev)`, `d_b = delta_z` and
`delta_in = matmul(W', delta_z)`. It stays `pure` — reads plus writes to the
`intent(out)` dummies only. The weights are stored as `W(n_out, n_in)` per
`.github/skills/neural-networks/SKILL.md`, so the forward pass is a single
`matmul` call and backpropagation needs no transpose convention.

#### Public API

| Symbol | Kind | Description |
|---|---|---|
| `DenseLayer` | `type, extends(AbstractLayer)` | A dense (fully-connected) layer with public components `weights(:,:)` (`n_out x n_in`), `bias(:)` (`n_out`), `activation` (optional owned `class(Activation), allocatable`; unallocated = identity activation), `n_in` and `n_out` (both `0` until `dense_init`), mirroring the open-component simplicity of `mActivations`/`mOptimizers`. Implements the five deferred bindings: `forward` (pure) as `activation(W*x + b)` (affine when unactivated, since 0.6.0), `backward` (pure, `dense_backward`) as one chain-rule step, `input_size` (pure, `dense_input_size`) as `n_in`, `output_size` (pure) as `n_out`, `parameter_count` (pure) as `n_out * n_in + n_out`. |
| `dense_init(self, n_in, n_out, act)` | `public module subroutine` | Allocates and ZERO-fills the parameters, establishing the shape invariants `size(weights,1) == n_out`, `size(weights,2) == n_in`, `size(bias) == n_out` and recording the dimensions. `act` is optional (added in 0.6.0): when present it is deep-copied into `self%activation` with `allocate(..., source=)` before any storage is released (alias-safe re-init); when absent — or on re-init without `act` — the component is cleared and the layer is affine. Allocates, so it is not `pure`; it releases any existing allocations first, so repeated init/resize is safe. Randomized init (Xavier/He + seed) is deliberately deferred to a future feature; the symmetric-zero caveat of zero weights is documented at the source level rather than hidden. |

### `mNetwork` — ordered layer container (public)

Defined in `src/mNetwork.f90` (version **0.6.0**). This is the first public
network type and the container planned in
[`memory/API_DESIGN.md`](memory/API_DESIGN.md) (section 3) to land: an ordered
stack of polymorphic `AbstractLayer` objects that maps one input vector to one
output vector by feeding the result of layer *i* into layer *i+1*. Since 0.6.0
it also owns the backpropagation driver (`network_backward`) and the gradient
container (`LayerGradient`) the later features build on, so it stays
deliberately generic — it talks to its layers only through the
`forward`/`backward`/`input_size`/`output_size`/`parameter_count` bindings and
to the loss only through the `value`/`gradient` bindings of `Loss`, never a
concrete layer kind. Unlike the layer/optimizer/activation modules, it **is**
re-exported through `mFortranNeuralNetwork` (`Network`, `network_init`;
`LayerGradient`/`network_backward` are not yet, see above). It
depends on `iso_fortran_env` (`real64`), `mAbstractLayer` and `mLosses`.

**Ownership.** `network_init` deep-copies the caller's layers (each slot is a
scalar `allocate(..., source=)` made with the source element's DYNAMIC type),
so a network is independent of the objects it was built from — no aliasing and
no dangling reference when the caller's temporaries go out of scope. The
consequence is that the original layer variables are *not* views into the
network; the future training driver mutates the parameters the network owns,
which is exactly why copies are the safer semantic.

**Why a `NetworkLayer` wrapper.** A Fortran `class(AbstractLayer)` array is
homogeneous (one dynamic type for every element) and gfortran additionally
rejects `allocate` of such an array because its base type is abstract. The
stack is therefore stored as an array of the **private `NetworkLayer` wrapper**
(a thin owning type holding a scalar `class(AbstractLayer), allocatable`), each
slot filled element-wise with `source=`. This is what lets the network deep-copy
and hold layers of *different* `AbstractLayer` extensions while compiling
cleanly under `-std=f2008`. The wrapper and the `items(:)` storage are private:
the public contract is `network_init` plus the two bindings below, so the
representation can change without touching the API.

**Fail-fast shape errors (documented exception).** Before any arithmetic,
`forward` validates the whole stack (empty/uninitialized network; input length
vs layer 1's `input_size`; each consecutive pair's `output_size`/`input_size`),
and on failure writes a diagnostic naming the offending position to the error
unit (stderr) and terminates with `error stop 1`. This is a deliberate,
source-documented exception to the "no I/O / no abort inside the library" rule
and to the `ierr`/`last_error` status-code model of `memory/API_DESIGN.md`
(section 6): shape errors need an immediate, clear message, Fortran has no
exceptions to catch, and a mismatched stack has no sane value to return. The
checks are planned to migrate to status codes when the training driver lands.
Because the abort would kill the test harness, the three mismatch tests use a
self-reinvocation convention (parent re-runs the program as a child and asserts
exit code 1).

#### Public API

| Symbol | Kind | Description |
|---|---|---|
| `Network` | `type` | Ordered stack of layers (input vector enters layer 1, answer leaves the last). Private storage (`items(:)`, a `NetworkLayer` wrapper array); public surface is the two bindings below plus `network_init`. |
| `network_init(net, layers)` | `public module subroutine` | Builds `net` as an **owning deep copy** of the ordered layer list `layers(:)` (`class(AbstractLayer)`, argument order = data-flow order). Not `pure` (it allocates); releases any previous stack first, so repeated init/resize — including shrinking — is safe (the `dense_init` idempotency pattern); a zero-length list yields an empty network. Topology is intentionally not validated here (a mismatched stack is reported by `forward`). |
| `net%forward(x) result(y)` | `type-bound procedure` → `network_forward` | Chains the layers on one 1-D input vector `x` and returns the last layer's output (`allocatable`, length = last layer's `output_size`). Validates the shapes up front, then feeds layer *i*'s output into layer *i+1*. Not `pure` (only because of the fail-fast checks). |
| `net%parameter_count() result(n)` | `type-bound procedure` → `network_parameter_count`, `pure` | Sum of `parameter_count` over every layer, so the driver sizes flat gradient/optimizer buffers without knowing layer kinds. Returns `0` for an uninitialized (no storage) or empty (zero-layer) network rather than failing. |
| `LayerGradient` | `type` | Per-layer parameter gradients for one example, as produced by `network_backward` (added in 0.6.0). Private components `d_weights(:,:)` / `d_bias(:)`, read through the `pure` copying accessors `%weights` and `%bias` (explicitly `public`, since the private component-part would otherwise hide them). |
| `network_backward(net, x, y_true, loss_fn, grads)` | `public module subroutine` (added in 0.6.0) | Differentiates `net` on one example: forward pass with a private per-layer input cache (`LayerCache`), seed `delta_out = loss_fn%gradient(y_pred, y_true)` at the last layer, then a reverse walk calling each layer's `backward` and storing `dL/dW`/`dL/db` in `grads(i)` — an `allocatable` array of `LayerGradient`, one entry per layer, ordered input → output. The network is **not** mutated (gradients are computed, applied later by an optimizer). An empty network yields `size(grads) == 0`; an uninitialized network, a shape mismatch or a wrong-length `y_true` fail fast. Not `pure` (allocates; fail-fast paths abort). The loss dummy is named `loss_fn` (gfortran name-collision workaround, see CHANGELOG 0.6.0). |

## Tests

Tests are standalone programs under `test/` named
`test<MainNameInPascalCase>.f90` (e.g. `testVersion.f90`), where the `program`
statement uses the same name as the file. Each prints `PASS <name>` on success
or aborts with `error stop 1` and a `FAIL <name> <reason>` message on failure,
and is auto-discovered by fpm and run from the repository root by `make test`
(→ `scripts/run_tests.sh`, the suite runner that drives `fpm test`).

| Test | Covers |
|---|---|
| `test/testVersion.f90` | `get_version()` equals the `VERSION` file contents (read from disk and trimmed at runtime; fpm runs test executables with CWD = the repo root) and has the same length. |
| `test/testOptimizersStep.f90` | One `GradientDescent%update` step matches `W - lr*dW` / `b - lr*db` exactly (independently computed), and the `intent(in)` gradients are left unmodified. |
| `test/testOptimizersZeroLr.f90` | `learning_rate = 0` leaves weights and biases unchanged (no-op step). |
| `test/testOptimizersConvergence.f90` | Repeated gradient-descent steps minimise a quadratic and converge to its analytic minimum. |
| `test/testOptimizersPolymorphic.f90` | A polymorphic `class(Optimizer)` variable calls the `GradientDescent` implementation. |
| `test/testActivationsRelu.f90` | ReLU `fn`/`deriv`, including the `deriv(0) = 0` kink convention. |
| `test/testActivationsSigmoid.f90` | Sigmoid `fn`/`deriv`: value at 0, symmetry, monotonicity, known values, and the derivative range `(0, 0.25]`. |
| `test/testActivationsSigmoidStability.f90` | `±1000` inputs stay finite and in-bounds via `ieee_arithmetic`, proving the overflow-safe branch. |
| `test/testActivationsPolymorphic.f90` | A polymorphic `class(Activation)` variable calls the correct deferred bindings. |
| `test/testActivationsHeavisidePolymorphic.f90` | A polymorphic `class(Activation)` variable calls the `Heaviside` bindings, including the `H(0) = 1` convention. |
| `test/testDenseLayerForward.f90` | `DenseLayer%forward` numeric correctness on a hand-built 3x2 layer (`x = [1,1]` → `[13,27,41]`), checked against hardcoded constants and an independently recomputed row-wise `W(i,:) * x + b(i)`; asserts the result length equals `n_out`. |
| `test/testDenseLayerShape.f90` | `dense_init` shape invariants on two shapes (3/2 and 4/3); an un-initialized layer reports `output_size() == 0`, `parameter_count() == 0` and unallocated arrays. |
| `test/testDenseLayerInit.f90` | `dense_init` records `n_in`/`n_out`, zero-fills weights and bias, yields `output_size() == n_out`; repeated init on an already-allocated layer works and fully overwrites the bookkeeping. |
| `test/testDenseLayerParamCount.f90` | `parameter_count == n_out * n_in + n_out` for two shapes and equals `size(weights) + size(bias)`; zero before init. |
| `test/testDenseLayerPolymorphic.f90` | A `class(AbstractLayer), allocatable` variable allocated from a `DenseLayer` source calls the concrete `output_size`, `parameter_count` and `forward` implementations. |
| `test/testNetworkForward.f90` | `Network` construction and the chained forward on a hand-built 2→3→1 `DenseLayer` stack against a hand-computed constant, plus a single-layer 2→3 network proving the result length equals the LAST layer's `output_size`. |
| `test/testNetworkOwnership.f90` | `network_init` deep-copies: mutating the caller's own layer objects after `network_init` leaves the network's forward result and `parameter_count` unchanged (no aliasing), with a sanity check that the caller's array really changed. |
| `test/testNetworkReinit.f90` | Repeated `network_init` on one variable is safe across 2→3→1 layers, a shrink (→1 layer) and a grow (→2 layers), asserting `parameter_count` and forward-result length after each call. |
| `test/testNetworkParamCount.f90` | `Network%parameter_count` sums `n_out*n_in + n_out` across layers (2→3 then 3→1 → 9 + 4 = 13); an empty (zero-layer) network yields 0. |
| `test/testNetworkUninitParamCount.f90` | A freshly declared (uninitialized, no storage) `Network` reports `parameter_count() == 0`. |
| `test/testNetworkInputMismatch.f90` | `forward` with a vector whose length ≠ layer 1's `input_size` fails fast (`error stop 1`), asserted via a self-reinvoking child process checked for exit code 1. |
| `test/testNetworkLayerMismatch.f90` | `forward` on a stack where layer 1's `output_size` ≠ layer 2's `input_size` fails fast (`error stop 1`), asserted via a self-reinvoking child process checked for exit code 1. |
| `test/testNetworkEmptyForward.f90` | `forward` on an empty (zero-layer) network fails fast (`error stop 1`), asserted via a self-reinvoking child process checked for exit code 1. |
| `test/testLossesMse.f90` | `MSELoss%value`/`%gradient` on hand-computed inputs (`L = 4/3`, `dL = [0, 0, -4/3]`), a central finite-difference gradient check against `value`, and the `n == 0` edge case (value 0, empty gradient). |
| `test/testDenseLayerBackward.f90` | `DenseLayer%backward` against hand-computed constants and central finite differences of a scalar probe loss, for an affine layer and for a layer with an owned `Sigmoid` (chain rule through the owned activation). |
| `test/testDenseLayerInitActivation.f90` | The optional 4th argument of `dense_init`: 3-arg calls stay affine; `source=` deep copy preserves the DYNAMIC type (hand-computed sigmoid/ReLU values); re-init without `act` clears; re-init with the layer's own component is alias-safe. |
| `test/testNetworkBackward.f90` | `network_backward` on a hand-computed 2→1→1 network (closed-form gradients, pinning the input→output ordering of `grads` and the `LayerGradient` accessor shapes), plus a 2→2→1 network with an owned ReLU checked against central finite differences of the whole network's MSE (catches a broken `delta_in` hand-off). |
| `test/testNetworkEmptyBackward.f90` | `network_backward` on an empty network returns `size(grads) == 0` instead of aborting, pinning the contrast with `forward` on the same network (fail-fast, asserted in a self-reinvoking child process). |
| `test/testBackpropFailFast.f90` | Four documented aborts with `error stop 1`, each asserted in a child process: `MSELoss%value`/`%gradient` with mismatched shapes, `network_backward` with a wrong-length `y_true`, and `network_backward` on an uninitialized network. |

## Build-system notes

### Version generation

`VERSION` is the single source of truth for the version string; every other
copy is derived by the build:

- **Library:** `VERSION` → `src/mVersion.f90` (module `mVersion` exposing
  the `library_version` parameter) → `get_version()`. The `Makefile`
  front-end generates the file into `src/` (git-ignored via `.gitignore`,
  never committed) so fpm compiles it as part of the library; it is
  regenerated whenever `VERSION` changes, and the `Makefile` aborts with a
  parse-time `$(error ...)` if `VERSION` is missing or empty.
- **Documentation:** `VERSION` → `ford.md.in` (template whose `version:` key
  holds the `@NN_VERSION@` placeholder) → `build/ford.md` → `build/docs/`
  (`make docs` substitutes the version and runs FORD; template paths are
  relative to `build/`, where the rendered config lives).

### Build engine (fpm)

Since `0.4.1` (see [`CHANGELOG.md`](CHANGELOG.md)) compilation is delegated to
**fpm** (Fortran Package Manager). fpm owns module dependency ordering, the
`build/` output tree, and running the discovered test programs; the root
`Makefile` is a thin front-end that injects the version module and then calls
`fpm build --profile release|debug` for compilation, and `scripts/run_tests.sh`
(→ `fpm test`) for the test suite.

- The Fortran 2008 strictness flag `-std=f2008` is passed to every fpm
  invocation via `--flag`, since fpm 0.12 has no manifest key for selecting
  the language standard. The `gfortran` toolchain is otherwise unchanged.
- The earlier hand-written gfortran rules and the `awk`-based `MODULE`/`USE`
  dependency discovery (recorded in the `0.0.0` release) were removed: that
  ordering is now fpm's responsibility.
