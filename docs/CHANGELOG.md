> **AI Generated**

# Changelog

All notable changes to this project are documented here, in [Keep a
Changelog](https://keepachangelog.com/) format, following [semantic
versioning](https://semver.org/). The current release is also recorded in the
`VERSION` file at the repository root. Entries are listed newest first.

## [0.6.1] - 2026-12-07

Developer tooling: a dedicated test-suite runner gives `make test` clean,
readable output. Several tests verify the library's fail-fast error paths by
re-invoking themselves as a child process that must `error stop 1`; under fpm's
default test harness those **expected** `ERROR STOP` lines and gfortran
backtraces leaked to the console and interleaved with the `PASS` lines, so a
fully green run looked like a wall of errors. This is a patch release: the
Fortran sources and the public API are untouched — `get_version()` and every
library module behave exactly as before; only how the suite is driven and
reported changed.

### Added

- **`scripts/run_tests.sh`** (new test-suite runner, the console front-end of
  `make test`): it separates building from running so a green run reads as
  green.
  - **Build and discovery stay fpm-driven** — `fpm test --runner true` builds
    and links every discovered test executable while the `true` runner
    intercepts execution (no test runs during the build, so no fail-fast noise,
    and a compilation error still aborts the run before any test executes);
    `fpm test --list` then supplies the discovered names. Auto-discovery is
    preserved: adding a new `test/test<Name>.f90` needs no edits to the script
    or the `Makefile`. Extra arguments are forwarded verbatim to fpm (e.g.
    `--flag "-std=f2008"`).
  - **One line per test, plus a summary** — each test binary is run from the
    repository root (some tests read files such as `./VERSION` relative to it)
    with its stdout *and* stderr captured, and the console shows exactly one
    `[i/N] PASS`/`FAIL <name>` line, followed by a final `RESULT:` line ("all
    N tests passed", or "P/N tests passed, K failed" with the failed-test
    list).
  - **Diagnostics only on real failures** — a test's captured output (and its
    exit status) is replayed only when that test genuinely fails; an expected
    fail-fast child abort therefore stays silent. Colour is emitted only on a
    terminal, so redirected and CI logs stay plain text.
  - **No early abort** — every test runs even after an earlier one fails, and
    the script exits non-zero when any test failed. A per-test wall-clock limit
    (default 300 s, overridable via the `TEST_TIMEOUT` environment variable)
    reports a hung test as a failure.

### Changed

- **The `Makefile` `test` target now runs `bash scripts/run_tests.sh --flag
  "$(FFLAGS)"`** instead of invoking `fpm test` directly. All historical target
  names are unchanged, auto-discovery of `test/test<Name>.f90` is preserved,
  and the `-std=f2008` flags still reach fpm (forwarded through the script).
- **`AGENTS.md`** clarifies that, in shell scripts, the `# AI Generated` marker
  goes immediately after the `#!` shebang line (a contributor convention with
  no user-facing effect).
- `get_version()` and the entire library API are **unchanged**; consumers and
  test sources are not affected.

### Notes

- The library version moves `0.6.0 → 0.6.1` (patch: tooling/output change, no
  API change); `get_version()` and the generated `mVersion` module derive
  `0.6.1` from `VERSION` automatically (no source changes needed).

## [0.6.0] - 2026-12-07

The **Backpropagation and Loss Functions** feature: the training machinery
that produces per-layer parameter gradients for one example and one loss,
without yet driving an optimization loop. It lands in three pieces — a loss
hierarchy (`mLosses`), a backward capability in the layer hierarchy (deferred
`backward` binding on `AbstractLayer`, implemented by `DenseLayer`, which
gains an optional owned activation), and a network-level driver
`network_backward` in `mNetwork` that seeds the output gradient from the loss
and walks the stack in reverse. Conceptual derivations:
`docs/NEURAL_NETWORK_THEORY.md` §3.1–3.4. Nothing is re-exported through
`mFortranNeuralNetwork` in this feature (see Notes); the training loop,
further losses/activations and the error model remain out of scope.

### Added

- **Loss hierarchy `mLosses`** (`src/losses.f90`), mirroring the
  `Activation` `fn`/`deriv` pairing of `mActivations`: an abstract `Loss`
  base plus the first concrete loss. Exports:

  - `Loss` — abstract base with two deferred bindings:
    `value(self, y_pred, y_true) result(loss_value)` (the scalar cost
    `L(y_pred, y_true)`) and `gradient(self, y_pred, y_true) result(dL)`
    (the seed `dL/dy_pred`, same shape as `y_pred`). The base carries no
    state; its abstract interfaces are declared after the type using the
    same forward-reference pattern as `mActivations`/`mOptimizers`.
  - `MSELoss` — plain mean squared error, `L = mean((y_pred - y_true)^2)`
    (no 1/2 factor, so the derivative keeps the 2):
    `dL/dy_pred = 2*(y_pred - y_true)/n`. `n == 0` is defined rather than
    0/0: `value` returns `0` (never a NaN) and `gradient` returns an empty
    array. A shape mismatch between `y_pred` and `y_true` fails fast with a
    constant-message `error stop`, consistent with the documented
    `mNetwork` exception until the error-model feature lands.
  - Deliberate deviation from the feature brief: the `value`/`gradient`
    bindings are **not** `pure` (the brief asked for pure). Fortran 2018
    forbids an `ERROR STOP` statement inside a `PURE` procedure, so the
    fail-fast check forces the impurity; both the module and the
    interfaces document this, and the `pure` prefix is expected to return
    when the error-model feature replaces the aborts with status codes.

- **Deferred `backward` binding on `AbstractLayer`**
  (`src/mAbstractLayer.f90`), implemented by `DenseLayer` as
  `dense_backward` (`src/mDenseLayer.f90`):

  ```fortran
  pure subroutine layer_backward(self, a_prev, delta_out, d_w, d_b, delta_in)
  ```

  Given the layer's input `a_prev` and the upstream gradient
  `delta_out = dL/d(activated output)`, one step fills the parameter
  gradients `d_w` (`n_out x n_in`) and `d_b` (`n_out`) and returns
  `delta_in = dL/d(input)` for the previous layer. The `DenseLayer`
  implementation recomputes the pre-activation `z = W*a_prev + b`, applies
  the activation derivative element-wise (identity when no activation is
  owned), forms `d_w` as the outer product `delta_z ⊗ a_prev` and
  `delta_in = matmul(W', delta_z)`. It stays **pure** (reads its
  `intent(in)` arguments and writes only the `intent(out)` gradients),
  preserving the "forward/backward pure, optimizer mutates" separation of
  `mOptimizers`; the caller owns the shapes, as `network_backward` does.
  The binding is deferred like the rest, so every new layer kind must state
  at compile time how it differentiates itself. Scope is a single example;
  batch aggregation belongs to the training loop.

- **Optional owned activation on `DenseLayer`** — a new public component
  `class(Activation), allocatable :: activation` and a new **optional
  fourth argument** of `dense_init`:
  `dense_init(self, n_in, n_out, act)` with
  `class(Activation), intent(in), optional :: act`. The activation is
  copied in with `allocate(..., source=)` — the same owning deep-copy
  semantics `network_init` gives the layers, with the DYNAMIC type (ReLU,
  Sigmoid, …) surviving the copy — so the layer is independent of the
  object it was built from. The argument is optional precisely so existing
  `dense_init(layer, n_in, n_out)` callers stay source-compatible and keep
  getting an affine layer: when `activation` is unallocated the layer is a
  pure affine transform (identity activation). Re-initialising without
  `act` clears a previously attached one; re-initialising with the
  layer's own component is guarded against `source=` aliasing (the copy is
  taken before any storage is released). `dense_forward` now applies the
  owned activation after the affine step, so `forward` and `backward`
  always agree on what the layer computes.

- **`LayerGradient` gradient container** (public in `mNetwork`, exported
  from the module but *not* through the umbrella): per-layer parameter
  gradients for one example. Its components (`d_weights(:,:)`,
  `d_bias(:)`) are **private** — the container cannot be reshaped from the
  outside — and are read through two `pure` copying accessors,
  `%weights` and `%bias`, which return copies so the storage stays private
  while the training loop can still hand the arrays to an optimizer.

- **Network backward driver `network_backward`** (`src/mNetwork.f90`):

  ```fortran
  subroutine network_backward(net, x, y_true, loss_fn, grads)
  ```

  It runs the forward pass to obtain the prediction (caching each layer's
  input in a private `LayerCache`, so the reverse walk needs no quadratic
  recomputation), seeds the output gradient with
  `loss_fn%gradient(y_pred, y_true)` at the last layer, then walks the stack
  in reverse calling each layer's `backward`, passing layer *i*'s
  `delta_in` on as layer *i-1*'s `delta_out`. `grads` is an `allocatable`
  array of `LayerGradient`, one entry per layer, ordered **input -> output**
  (the same order `network_init` takes), each entry sized from the layer's
  declared dimensions before the layer fills it. The network is **not
  mutated** — gradients are computed, not applied (the optimizer applies
  them in the training-loop feature). An *empty* network (zero layers) is
  not an error: it has no parameters to differentiate, so it yields
  `size(grads) == 0`, consistent with the empty-network `parameter_count` =
  0 precedent; an *uninitialized* network (no storage), a wrong-length
  input vector, a stack mismatch and a wrong-length `y_true` all fail fast
  through the same `network_fail` diagnostic path as `forward`.

- **Six test programs** for this feature (all passing; the suite is now 30
  tests, all green):

  | Test | Covers |
  |---|---|
  | `test/testLossesMse.f90` | `MSELoss%value`/`%gradient` on hand-computed inputs (`L = 4/3`, `dL = [0, 0, -4/3]`), a central finite-difference gradient check of `gradient` against `value`, and the `n == 0` edge case (value 0, empty gradient). |
  | `test/testDenseLayerBackward.f90` | `DenseLayer%backward` gradient check on hand-computed constants and central finite differences of a scalar probe loss, for an affine layer (no activation) and for a layer with an owned `Sigmoid` (proving the chain rule runs through the owned activation). |
  | `test/testDenseLayerInitActivation.f90` | The optional 4th argument of `dense_init`: 3-arg calls keep an unallocated (affine) activation; `source=` deep copy preserves the DYNAMIC type (checked against hand-computed sigmoid/ReLU values); re-init without `act` clears; re-init with the layer's own component is alias-safe. |
  | `test/testNetworkBackward.f90` | `network_backward` on a hand-computed 2→1→1 network (closed-form gradients, pinning the input→output ordering of `grads` and the accessor shapes), plus a 2→2→1 network with an owned ReLU whose analytic gradients match central finite differences of the whole network's MSE — the check that catches a broken `delta_in` hand-off. |
  | `test/testNetworkEmptyBackward.f90` | `network_backward` on an empty network returns `size(grads) == 0` instead of aborting, pinning the contrast with `forward` on the same network (fail-fast, asserted in a self-reinvoking child process). |
  | `test/testBackpropFailFast.f90` | Four documented aborts with `error stop 1`, each asserted in a child process (self-reinvocation convention): `MSELoss%value` and `%gradient` with mismatched shapes, `network_backward` with a wrong-length `y_true`, and `network_backward` on an uninitialized network. |

### Changed

- **`mAbstractLayer` gained a fifth deferred binding `backward`**
  (interface `layer_backward_interface`, `pure`), between `forward` and
  `input_size`. A layer that knows how to transform an upstream gradient is
  the piece the network driver chains, so the chain rule stays with the
  layers that own the parameters. `DenseLayer` implements it as
  `dense_backward`. The forward-only restriction of 0.4.0 is thereby
  lifted; the "forward/backward pure, optimizer mutates" split is intact.
- **`DenseLayer%forward` now applies the owned activation** after the
  affine step (`y = activation(W*x + b)`); with no activation attached the
  behaviour is byte-for-byte the previous pure affine `y = W*x + b`, so all
  pre-0.6.0 callers and tests stay valid.
- **`mNetwork` now depends on `mLosses`** (for the `Loss` seed gradient)
  and exports two additional public symbols, `LayerGradient` and
  `network_backward`. The module talks to its layers through the five
  `AbstractLayer` bindings — never a concrete layer kind — as before.
- The `mLosses`, `mAbstractLayer`, `mDenseLayer` and `mNetwork` module
  `@version` FORD tags were synced to `0.6.0` to track the `VERSION` file.

### Notes

- **Deliberate deviations, all documented in the sources:**
  - the `mLosses` bindings are **not pure** (the feature brief asked for
    pure): `ERROR STOP` inside a `PURE` procedure is forbidden, so the
    fail-fast shape check forces the impurity; this is the same documented
    exception to the "no abort inside the library" rule that `mNetwork`
    already applies, and it migrates to status codes with the
    error-model feature.
  - several dummies/results were **renamed to dodge a gfortran name-
    collision defect**: a dummy or result identical (ignoring case) to an
    imported derived-type name breaks gfortran's type resolution — hence
    `act` (not `activation`) in `dense_init`, `loss_fn` (not `loss`) in
    `network_backward` and `loss_value` (not `loss`) as the result of
    `Loss%value`. Positions, types and intents are unchanged, so positional
    callers are unaffected.
  - **no umbrella re-exports yet**: `mLosses` and `LayerGradient`/
    `network_backward` are reached directly for now; they become
    user-facing through `mFortranNeuralNetwork` together with `train` and
    the typed `LOSS_*` kind constants in a later feature (same deferral
    pattern as `OPT_*`/`ACT_*`).
- The library version moves `0.5.0 → 0.6.0` (new functionality,
  backward-compatible: `get_version()` and every existing binding keep
  their signatures; `dense_init` only gained an optional argument).

## [0.5.0] - 2026-12-04

The **Network Container**: the first public `Network` type, an ordered stack of
polymorphic layers able to run a chained forward pass. This is the container the
later features (backpropagation, losses, the training loop) build on, and it is
the first internal abstraction to be re-exported through `mFortranNeuralNetwork`
— a consumer can now build and evaluate a network by `USE`ing only the umbrella
module. Backpropagation, gradient storage, loss functions and training remain
out of scope (future features).

### Added

- **Network container `mNetwork`** (`src/mNetwork.f90`), the first public
  network type and the container planned in
  [`memory/API_DESIGN.md`](memory/API_DESIGN.md) (section 3) to land. It holds
  an ordered stack of `AbstractLayer` objects and maps one input vector to one
  output vector by feeding the result of layer *i* into layer *i+1*. It talks to
  its layers only through the `forward`/`input_size`/`output_size`/
  `parameter_count` bindings, never a concrete layer kind, so it stays generic
  over layer types. Exports:

  - `Network` — the ordered stack type. Its storage (a private `items(:)`
    array) is encapsulated; the public surface is the `forward` and
    `parameter_count` type-bound bindings plus the `network_init` constructor.
    Internally the stack is held as an array of a **private `NetworkLayer`
    wrapper**, each slot owning a scalar `class(AbstractLayer), allocatable`:
    Fortran polymorphic arrays are homogeneous (one dynamic type for every
    element) and gfortran additionally rejects `allocate` of a `class(...)`
    array whose base is abstract, so the wrapper is what lets a single network
    hold layers of *different* `AbstractLayer` extensions while still compiling
    cleanly under `-std=f2008`. The wrapper is private and free to change.
  - `network_init(net, layers)` — the public module subroutine that builds
    `net` as an **owning deep copy** of the ordered layer list (`layers(1)` is
    pushed through first; the argument order is the data-flow order). Each
    element is copied with `allocate(..., source =)` — a scalar polymorphic
    allocation created with the DYNAMIC type of its source — so the network is
    independent of the caller's objects (no aliasing, no dangling reference
    when the caller's temporaries go out of scope). Like `dense_init` it is not
    `pure` (it allocates), it releases any previous stack first, so repeated
    init/resize on one variable is safe (including shrinking), and a
    zero-length list yields an empty network. The topology is deliberately NOT
    validated here — a mismatched stack is rejected by `forward`, so an
    inconsistent network can still be inspected.
  - `net%forward(x) result(y)` — the chained forward pass. It validates the
    whole stack once before any arithmetic, then chains the layers; the result
    is `allocatable` and its length equals the last layer's `output_size`.
  - `net%parameter_count() result(n)` — the sum of `parameter_count` over every
    layer, so the future driver can size flat gradient/optimizer buffers without
    knowing the layer kinds. `pure`; an uninitialized (no storage) or empty
    (zero-layer) network returns `0` rather than failing.

- **Fail-fast shape validation** in `network_forward` (documented, deliberate).
  Before any arithmetic the pass checks that the network holds layers, that the
  incoming vector length equals layer 1's `input_size`, and that for every
  consecutive pair layer *i*'s `output_size` equals layer *i+1*'s `input_size`.
  Each failure writes a diagnostic naming the offending position to the error
  unit (stderr) and terminates with `error stop 1`. This is an explicit,
  documented exception to the "no I/O / no `error stop` inside the library" rule
  and to the `ierr` status-code model of `memory/API_DESIGN.md` (section 6):
  shape errors require an immediate, clear message, Fortran has no exceptions,
  and letting `matmul` fail on a mismatched vector is neither fail-fast nor
  portable (without `-fcheck=all` it is undefined behaviour). The checks are
  planned to migrate to status codes when the training driver lands.

- **Eight test programs** for `mNetwork` (all passing; the suite is now 24
  tests, all green):

  | Test | Covers |
  |---|---|
  | `test/testNetworkForward.f90` | `Network` construction and the chained forward on a hand-built 2→3→1 `DenseLayer` stack against a hand-computed constant, plus a single-layer 2→3 network proving the result length equals the LAST layer's `output_size`. |
  | `test/testNetworkOwnership.f90` | `network_init` deep-copies: after `network_init`, mutating the caller's own layer objects leaves the network's forward result and `parameter_count` unchanged (no aliasing), with a sanity check that the caller's array really changed. |
  | `test/testNetworkReinit.f90` | Repeated `network_init` on one variable is safe across 2→3→1 layers, a shrink (→1 layer) and a grow (→2 layers), asserting `parameter_count` and forward-result length after each call. |
  | `test/testNetworkParamCount.f90` | `parameter_count` sums `n_out*n_in + n_out` across layers (2→3 then 3→1 → 9 + 4 = 13), and an empty (zero-layer) network yields 0. |
  | `test/testNetworkUninitParamCount.f90` | A freshly declared (uninitialized, no storage) `Network` reports `parameter_count() == 0`. |
  | `test/testNetworkInputMismatch.f90` | `forward` with a vector whose length ≠ layer 1's `input_size` aborts with `error stop 1`. |
  | `test/testNetworkLayerMismatch.f90` | `forward` on a stack where layer 1's output width ≠ layer 2's input width aborts with `error stop 1`. |
  | `test/testNetworkEmptyForward.f90` | `forward` on an empty (zero-layer) network aborts with `error stop 1`. |

  The three fail-fast tests cannot run the abort in-process (the harness
  requires every test to exit 0), so each re-invokes itself as a child process
  with a `child` argument and asserts the child exited with code 1; a child that
  unexpectedly does not abort stops with a distinct sentinel (9) so "aborted
  correctly" is kept apart from "failed to abort".

### Changed

- **`mAbstractLayer` gained a fourth deferred binding `input_size`** (interface
  `layer_input_size_interface`, `pure`, returning the input width `n_in`). The
  up-front shape validation needs the *input* width of the consumer layer, which
  the original `output_size`-only interface could not answer. It is deferred on
  purpose so every new layer kind must state, at compile time, the width it
  consumes. `DenseLayer` implements it as `dense_input_size` (returns `n_in`).
- **`mFortranNeuralNetwork` now re-exports `Network` and `network_init`** (in
  addition to `get_version`). This is the first time an internal abstraction
  crosses the umbrella boundary; the layer hierarchy (`AbstractLayer`,
  `DenseLayer`) stays internal — a consumer reaches a network through the
  `Network` type only.
- The `mNetwork`, `mAbstractLayer`, `mDenseLayer` and `mFortranNeuralNetwork`
  module `@version` FORD tags were synced to `0.5.0` to track the `VERSION`
  file.

### Notes

- The library version moves `0.4.1 → 0.5.0` (new functionality,
  backward-compatible: `get_version()` and every existing binding are unchanged);
  `get_version()` and the generated `mVersion` module derive `0.5.0` from
  `VERSION` automatically (no source changes needed).
- The feature brief quoted the two-layer parameter total as 16; the arithmetic
  total for a 2→3 then 3→1 stack is `(3*2+3) + (1*3+1) = 13`, which is what the
  test asserts.

## [0.4.1] - 2026-10-28

Build-system migration: the **Fortran Package Manager (fpm)** is now the
build/dependency engine for compilation, with the root `Makefile` kept as a
thin front-end. This is a patch release: the Fortran sources and the public
API are untouched — `get_version()` and every library module behave exactly
as before; only the tooling that compiles, tests and cleans the project
changed.

### Added

- **`fpm.toml`** (new manifest at the repository root): fpm is now the
  build/dependency engine. With auto-discovery enabled (`auto-executables`,
  `auto-tests` and `auto-examples` in `[build]`), fpm finds the library
  under `src/` and every standalone test program under `test/*.f90`, and
  owns compilation, module dependency ordering and the `build/` tree. The
  default `gfortran` toolchain is unchanged. The `version` key in the
  manifest is a placeholder — `VERSION` remains the single source of truth.

### Changed

- **The root `Makefile` is now a thin front-end.** It derives
  `VERSION_TEXT` from the `VERSION` file (the parse-time `$(error ...)`
  guard is kept), generates the version module, and invokes fpm. All the
  hand-written gfortran object rules and awk-based module-dependency
  machinery were removed. Target names are unchanged and map onto fpm:
  - `make release` → `fpm build --profile release`
  - `make debug` → `fpm build --profile debug`
  - `make test` → `fpm test`
  - `make docs` → unchanged `sed` + `ford` flow rendering `ford.md.in`
  - `make clean` → `fpm clean --skip` plus `rm -rf build` and removal of
    the generated version module
- **The generated version module moved from `build/generated/mVersion.f90`
  to `src/mVersion.f90`** so fpm compiles it as part of the library. It is
  still derived from `VERSION` as the single source of truth and remains
  git-ignored (never committed, regenerated at build time).
- **Test directory renamed `tests/` → `test/` (singular)**, the fpm
  auto-discovery location for test programs. The 16 test programs are
  unchanged and all pass; fpm runs test executables with CWD = the repo
  root, so `testVersion`'s relative read of the `VERSION` file keeps
  working.
- **Fortran 2008 (`-std=f2008`) is now passed to fpm via `--flag` on every
  invocation**, since fpm 0.12 has no manifest key for selecting the
  language standard. The gfortran toolchain itself is unchanged.
- **`.gitignore` now lists `src/mVersion.f90`** (the relocated generated
  module) and the FORD config `ford.md.in` had its exclude path updated
  `../tests` → `../test`.
- `get_version()` and the entire library API are **unchanged**; consumers
  and tests are not affected.

### Notes

- The library version moves `0.4.0 → 0.4.1` (patch: build/tooling change,
  no API change); `get_version()` and the generated `mVersion` module
  derive `0.4.1` from `VERSION` automatically (no source changes needed).

## [0.4.0] - 2026-10-27

### Added

- **Abstract layer base `mAbstractLayer`** (`src/mAbstractLayer.f90`), the
  third internal module of the architecture planned in
  [`memory/API_DESIGN.md`](memory/API_DESIGN.md) (section 3, `AbstractLayer`)
  to land. It defines the abstract base type `AbstractLayer` for all layer
  kinds, with three deferred `pure` type-bound bindings:

  - `forward(self, x) result(y)` — pure evaluation of the layer on a 1-D
    input vector `x(:)`, returning a 1-D output vector `y(:)`. The result is
    declared `allocatable` because the abstract interface cannot fix the
    output length from the base type alone (only the concrete implementation
    knows `n_out`); each concrete implementation allocates the correct size.
  - `output_size(self) result(n)` — the output dimension the layer produces,
    used by the future network driver to validate layer-to-layer shape
    compatibility and allocate caches.
  - `parameter_count(self) result(n)` — the total number of trainable
    scalars (weights plus biases), used by the future driver to size flat
    gradient and optimizer state buffers.

  The forward-only v1 design is intentional: backward/gradient methods are
  deliberately excluded here because the network driver owns backpropagation
  (`docs/memory/API_DESIGN.md` section 3). Like `mOptimizers`/`mActivations`
  the module depends solely on `iso_fortran_env` (`real64`), its abstract
  interfaces use the same forward-reference-after-declaration pattern as
  those modules, and it is **not** re-exported through
  `mFortranNeuralNetwork`: no `Network` type exists yet, so it is consumed
  directly (by the tests below) and will be wired into the umbrella module
  when the network layer arrives.

- **Concrete dense layer `mDenseLayer`** (`src/mDenseLayer.f90`), the first
  concrete `extends(AbstractLayer)` type, implementing the fully-connected
  affine transform `y = matmul(W, x) + b`. No activation is applied —
  pairing a layer with an `Activation` from `mActivations` is the future
  network driver's job, which keeps this type a pure affine transform. The
  weights are stored as `W(n_out, n_in)` per
  `.github/skills/neural-networks/SKILL.md`, so the forward pass is a single
  `matmul` call and backpropagation needs no transpose convention. Exports:

  - `DenseLayer` — the layer type with public components `weights(:,:)`
    (`n_out x n_in`), `bias(:)` (`n_out`), `n_in` and `n_out` (both `0`
    until initialized), mirroring the pragmatic open-component simplicity
    of `mActivations`/`mOptimizers`. It implements the three deferred
    bindings: `forward` (pure) as `matmul(W, x) + b`, `output_size` (pure)
    as `n_out`, and `parameter_count` (pure) as `n_out * n_in + n_out`.
  - `dense_init(self, n_in, n_out)` — the public module subroutine that
    (re)establishes the shape invariants `size(weights, 1) == n_out`,
    `size(weights, 2) == n_in` and `size(bias) == n_out` and records the
    dimensions. It allocates, so it is deliberately not `pure`; it
    ZERO-fills weights and biases and releases any existing allocations
    first, so calling it repeatedly (or resizing) an already-allocated
    layer is safe.

  Randomized weight initialization (Xavier/He with a stored seed, per
  `.github/skills/neural-networks/SKILL.md`) is deliberately **deferred** to
  a future feature alongside the network driver. The symmetric-zero caveat
  of zero-initialized weights — every neuron of a trained layer would be
  identical and symmetry would never break — is documented at the source
  level rather than hidden, and real training must replace the zero fill
  first. Like `mAbstractLayer`, the module is **not** re-exported through
  `mFortranNeuralNetwork`.

- **Five test programs** for `mAbstractLayer`/`mDenseLayer` (all passing;
  the suite is now 16 tests, all green; release and debug builds
  warning-free):

  | Test | Covers |
  |---|---|
  | `tests/testDenseLayerForward.f90` | `DenseLayer%forward` numeric correctness on a hand-built 3x2 layer (W rows `[1,2]`, `[3,4]`, `[5,6]`, bias `[10,20,30]`, `x = [1,1]` → `[13,27,41]`), checked against both hardcoded constants and an independently recomputed row-wise `W(i,:) * x + b(i)`; asserts the result length equals `n_out`. |
  | `tests/testDenseLayerShape.f90` | `dense_init` shape invariants on two shapes (3/2 and 4/3): `size(weights,1) == n_out`, `size(weights,2) == n_in`, `size(bias) == n_out`; an un-initialized layer reports `output_size() == 0`, `parameter_count() == 0` and unallocated arrays. |
  | `tests/testDenseLayerInit.f90` | `dense_init` records `n_in`/`n_out`, zero-fills weights and bias (the v1 contract), yields `output_size() == n_out`; repeated init on an already-allocated layer works and fully overwrites the bookkeeping. |
  | `tests/testDenseLayerParamCount.f90` | `parameter_count == n_out * n_in + n_out` for two shapes and equals `size(weights) + size(bias)`; zero before init. |
  | `tests/testDenseLayerDispatch.f90` | Polymorphic dispatch through a `class(AbstractLayer), allocatable` variable allocated from a `DenseLayer` source: `output_size`, `parameter_count` and `forward` all resolve to the concrete dense implementations (the headline deliverable). |

### Notes

- Both new modules are **not** re-exported through `mFortranNeuralNetwork`
  yet (consistent with `mOptimizers` and `mActivations`); they will be wired
  into the umbrella module when `Network` lands.
- The `mAbstractLayer` and `mDenseLayer` module `@version` FORD tags were
  synced to `0.4.0` to track the `VERSION` file, per the documentation rule
  that `@version` mirrors `VERSION`.
- The library version moves `0.3.0 → 0.4.0` (new functionality,
  backward-compatible); `get_version()` and the generated `mVersion` module
  derive `0.4.0` from `VERSION` automatically (no source changes needed).

## [0.3.0] - 2026-10-26

### Added

- **`Heaviside` activation** (`src/activations.f90`), the third concrete
  `extends(Activation)` type in `mActivations`, added alongside the existing
  `ReLU` and `Sigmoid`. The abstract `Activation` base and its deferred
  `fn`/`deriv` bindings (`docs/memory/API_DESIGN.md` section 3,
  `.github/skills/neural-networks/SKILL.md`) are unchanged; `Heaviside` simply
  supplies a third pair of overrides following the same activation/derivative
  pairing. It implements the Heaviside step function
  ([Wikipedia](https://en.wikipedia.org/wiki/Heaviside_step_function)),
  `H(x) = 0` for `x < 0` and `H(x) = 1` for `x >= 0`, with the documented
  `H(0) = 1` convention. Like the other activations its bindings are `pure`
  and applied element-wise to a 1-D `real(real64)` array `z(:)`:

  - `fn` returns the `{0, 1}` values directly via
    `merge(1.0_real64, 0.0_real64, z >= 0.0_real64)`, so the result is exactly
    `1` at and above the origin and `0` below it (a subset of `[0, 1]`).
  - `deriv` returns the classical pointwise derivative `0` for every element,
    including `z = 0` (consistent with the ReLU kink choosing the `0`
    subgradient). NOTE: the generalized/distributional derivative of the step
    function is the Dirac delta `delta(x)`, which has no finite real-number
    representation — this is exactly why a pure step activation is not
    trainable by standard SGD gradient descent (the gradient vanishes almost
    everywhere, so no useful weight updates flow through it). The type is
    therefore provided as a hard-threshold/indicator building block rather
    than as a hidden-layer activation; see `heaviside_deriv` for the same
    explanation at the source level, mirroring how the ReLU/Sigmoid entries
    document their derivative conventions.

  As with `ReLU`/`Sigmoid` and `mOptimizers`, `mActivations` remains **not**
  re-exported through `mFortranNeuralNetwork` (no `Layer`/`Network` type exists
  yet) and this feature only added `public :: Heaviside`. The module still
  depends solely on `iso_fortran_env` (`real64`).

- **Two test programs** for `Heaviside` (all passing; the suite is now 11
  tests, all green; release and debug builds warning-free):

  | Test | Covers |
  |---|---|
  | `tests/testActivationsHeaviside.f90` | Direct `Heaviside` `fn`/`deriv` checks on a mixed-sign vector: the `{0, 1}` membership of every `fn` result, the `H(0) = 1` kink convention (pinned both by a dedicated single-element call and by the mixed-sign mask), and that `deriv` is identically `0` for every element including `z = 0`. |
  | `tests/testActivationsHeavisideDispatch.f90` | Polymorphic dispatch through a `class(Activation)` variable allocated to `Heaviside`, proving the deferred bindings resolve to the Heaviside implementations (`fn` → `{0, 1, 1}`, `deriv` → `{0, 0, 0}` on a negative/zero/positive input). |

### Notes

- The `mActivations` module `@version` FORD tag was synced to `0.3.0` to track
  the `VERSION` file, per the documentation rule that `@version` mirrors
  `VERSION`.
- The library version moves `0.2.0 → 0.3.0` (new functionality,
  backward-compatible); `get_version()` and the generated `mVersion` module
  derive `0.3.0` from `VERSION` automatically (no source changes needed).

## [0.2.0] - 2026-10-21

### Added

- **Internal activation module `mActivations`** (`src/activations.f90`), the
  second piece of the architecture planned in
  [`memory/API_DESIGN.md`](memory/API_DESIGN.md) (section 3, `mActivations`)
  to land. It follows the activation/derivative pairing prescribed by the
  neural-network implementation skill
  (`.github/skills/neural-networks/SKILL.md`): every trainable activation
  supplies both halves, and the derivative is taken with respect to the
  pre-activation `z`, which is exactly what backpropagation multiplies the
  upstream gradient by. Exports:

  - `Activation` — abstract base type for element-wise activations with two
    deferred bindings, `fn(self, z)` (the activation value `a = f(z)`) and
    `deriv(self, z)` (the derivative `d = df/dz`), both applied element-wise
    to a 1-D `real(real64)` array `z(:)` and returning a same-shape array.
    The base is stateless and both bindings are `pure`.
  - `ReLU` — first concrete extension, `a = max(0, z)`, with derivative `1`
    for `z > 0` else `0`. The ReLU kink at `z = 0` has no true derivative;
    the documented convention `deriv(0) = 0` is used (the alternative
    subgradient `1` would silently revive units sitting exactly at the kink).
  - `Sigmoid` — second concrete extension, `a = 1 / (1 + exp(-z))`, evaluated
    via a branch-stabilised form (`1/(1+exp(-z))` for `z >= 0`,
    `exp(z)/(1+exp(z))` for `z < 0`) so the exponential never overflows to
    `INF`/`NaN` for any finite `z`. The derivative reuses that stable value as
    `d = a * (1 - a)`, so backpropagation never recomputes an exponential and
    the derivative path inherits the same overflow-safety.

  Like `mOptimizers`, the module depends only on `iso_fortran_env` (`real64`)
  and is deliberately **not yet re-exported** through
  `mFortranNeuralNetwork`: no `Network`/`Layer` type exists yet, so
  `mActivations` is consumed directly by tests today and will be wired into
  the umbrella module when the network layer arrives. The planned `ACT_*`
  typed dispatch-kind constants were likewise deferred to that feature,
  parallel to how `OPT_SGD` was left out of `mOptimizers`.

- **Four test programs** for `mActivations` (all passing; the suite is now 9
  tests, all green; debug and release builds warning-free):

  | Test | Covers |
  |---|---|
  | `tests/testActivationsRelu.f90` | ReLU `fn`/`deriv`, including the `deriv(0) = 0` kink convention. |
  | `tests/testActivationsSigmoid.f90` | Sigmoid `fn`/`deriv`: value at 0, symmetry, monotonicity, known values, and the derivative range `(0, 0.25]`. |
  | `tests/testActivationsSigmoidStability.f90` | `±1000` inputs stay finite and in-bounds via `ieee_arithmetic`, proving the overflow-safe branch. |
  | `tests/testActivationsDispatch.f90` | Polymorphic dispatch through a `class(Activation)` polymorphic variable proves the deferred bindings resolve correctly. |

### Notes

- **Why `fn`/`deriv` are not `elemental`.** The deferred bindings must accept
  the passed-object dummy, which is polymorphic (`class(Activation)`), and
  `elemental` procedures forbid polymorphic dummies. They therefore take a 1-D
  assumed-shape array `z(:)` and apply their formula element-wise in their
  implementations; both concrete implementations are `pure`, and the abstract
  interfaces are `pure` as well so the specific bindings conform (a deferred
  binding and its implementation must agree on purity).
- The library version moves `0.1.0 → 0.2.0` (new functionality,
  backward-compatible); `get_version()` and the generated `mVersion` module
  derive `0.2.0` from `VERSION` automatically (no source changes needed).

## [0.1.0] - 2026-10-19

### Added

- **Internal optimizer module `mOptimizers`** (`src/optimizers.f90`), the
  first piece of the architecture planned in
  [`memory/API_DESIGN.md`](memory/API_DESIGN.md) (sections 3, 4, 5, 6, 10) to
  land. It follows the "separate update pass" pattern prescribed by the
  neural-network implementation skill: forward and backward passes stay pure
  and only the optimizer mutates parameters. Exports:

  - `Optimizer` — abstract base type for parameter-update strategies with a
    single deferred binding `update(self, weights, bias, d_weights, d_bias,
    learning_rate)`. The base is an opaque, stateless strategy (no
    constructor needed); stateful optimizers extend it with their own
    components.
  - `GradientDescent` — first concrete extension, implementing the plain
    in-place step `W = W - lr*dW`, `b = b - lr*db` over a single layer's
    weight matrix `W(n_out, n_in)` and bias vector `b(n_out)`. Given
    whole-training-set gradients this is full-batch gradient descent; given
    mini-batch gradients it is SGD — the optimizer is agnostic to how the
    gradients were formed.

  The module depends only on `iso_fortran_env` (`real64`) and is
  deliberately **not yet re-exported** through `mFortranNeuralNetwork`: no
  `Network` type exists yet, so `mOptimizers` is consumed directly by tests
  today and will be wired into the umbrella module when the network layer
  arrives.

- **Four test programs** for `mOptimizers` (all passing; debug and release
  builds warning-free):

  | Test | Covers |
  |---|---|
  | `tests/testOptimizersStep.f90` | Exact single-step arithmetic (`W - lr*dW`, `b - lr*db`) against independently computed expectations, and that `update` never writes through the `intent(in)` gradient arrays. |
  | `tests/testOptimizersZeroLr.f90` | `learning_rate = 0` is a no-op: weights and biases are left bit-identical. |
  | `tests/testOptimizersConvergence.f90` | Repeated steps minimise a quadratic and converge to its known analytic minimum. |
  | `tests/testOptimizersDispatch.f90` | Virtual dispatch: a `class(Optimizer)` polymorphic variable calls the `GradientDescent` implementation. |

### Notes

- **`GradientDescent`, not `SGD`.** `API_DESIGN.md` originally named the v1
  optimizer `SGD`; per the human's feature note (`features/20261018_01_optimizer-gd.md`)
  the concrete type is named `GradientDescent`, since the strategy itself is
  batch-agnostic (see above). Momentum and Adam remain deferred per
  `API_DESIGN.md` section 11 and are **not** implemented.
- The library version moves `0.0.2 → 0.1.0` (new functionality,
  backward-compatible); `get_version()` and the generated `mVersion` module
  derive `0.1.0` from `VERSION` automatically (no source changes needed).

## [0.0.2] - 2026-10-18

### Changed

- **Version single source of truth (build-derived).** The version string was
  previously hand-maintained in four places — `VERSION`, the `library_version`
  constant in `src/fortranNeuralNetwork.f90`, `expected_version` in
  `tests/testVersion.f90` and `version:` in `ford.md` — and could desync. It is
  now derived from `VERSION` alone at build time (pure Fortran 2008, no C
  preprocessor):
  - The `Makefile` reads `VERSION` into `VERSION_TEXT` (with a parse-time
    `$(error ...)` guard when the file is missing or empty) and generates
    `build/generated/mVersion.f90`, defining module `mVersion` with
    `public :: library_version` as a character parameter. The generated file
    lives in git-ignored `build/` and is regenerated whenever `VERSION`
    changes.
  - `src/fortranNeuralNetwork.f90` no longer holds a version literal; it
    `use`s `mVersion, only: library_version` and `get_version()` returns it.
    The library public API (`get_version`) is unchanged.
  - `tests/testVersion.f90` no longer hard-codes the expected version: it
    reads the `VERSION` file at runtime (the working directory is the repo
    root under `make test`), trims it, and asserts `get_version()` equals it
    with equal length; the `PASS`/`FAIL`/`error stop` convention is preserved.
  - `ford.md` was replaced by the template `ford.md.in`, whose `version:` key
    holds a `@NN_VERSION@` placeholder; `make docs` substitutes `VERSION_TEXT`
    into `build/ford.md` (template paths are relative to `build/`: `src_dir
    ../src`, `output_dir ../build/docs`, `exclude_dir ../tests ../build`) and
    runs FORD on it.

### Notes

- The version literal now exists only in `VERSION`; `get_version()`, the
  generated `mVersion` module and the rendered FORD documentation all derive
  `0.0.2` from it, and editing `VERSION` alone propagates everywhere.

## [0.0.1] - 2026-10-18

### Changed

- **Naming conventions (supersedes the `0.0.0` "approved naming exception").** The
  rules in `AGENTS.md` were relaxed and a module-naming convention adopted:
  - A source `.f90` file's name no longer has to equal the module it contains
    (e.g. `fortranNeuralNetwork.f90` defining `mFortranNeuralNetwork` is now the
    standard, not an exception).
  - Modules follow `m` + `PascalCase` (e.g. `mLayer`, `mFortranNeuralNetwork`);
    derived types remain `PascalCase` and procedures/variables/constants remain
    `snake_case`.
  - Tests are named `test<MainNameInPascalCase>.f90` with a same-named `program`
    (e.g. `testVersion.f90` / `program testVersion`); the `Makefile` now discovers
    `tests/test*.f90` instead of `tests/test_*.f90`.

### Notes

- The library version string, the test's expected value, the `@version` FORD tag
  and `ford.md` were all synced to `0.0.1`.
- `ford.md` carries its `> **AI Generated**` marker as the first body
  line below the FORD `key: value` meta block, because FORD's
  Markdown "meta" parser cannot carry a leading `#`-style comment as
  the file's first line. This mirrors the build-system adaptation
  style of the `0.0.0` entry.

## [0.0.0] - 2026-10-17

Initial project bootstrap (branch `feature/project-bootstrap`). Establishes
the library entry point, the build system, the first test, and the version
file.

### Added

- **Library entry-point module `mFortranNeuralNetwork`**
  (`src/fortranNeuralNetwork.f90`). Public API:

  - `pure function get_version() result(version)` →
    `character(len=:), allocatable` — returns the library version string
    (`"0.0.0"` at this release).

  The version string is held in the private named constant `library_version`,
  kept in sync with the `VERSION` file, so consumers never depend on a
  hard-coded literal.

- **Root `Makefile`** with the four standard targets:

  | Target | Behavior |
  |---|---|
  | `make release` | Optimized build (`-O2`), artifacts in `build/release/` |
  | `make debug`   | Checked build (`-g -fcheck=all -Wall -Wextra`), artifacts in `build/debug/` |
  | `make test`    | Builds and runs every `tests/test_*.f90` against the debug build |
  | `make clean`   | Removes all build artifacts |

  Compiler: `gfortran` with `-std=f2008`. Library sources under `src/` and
  tests under `tests/test_*.f90` are discovered automatically; adding a source
  or test requires no `Makefile` edits.

- **Test `tests/test_version.f90`** — verifies that `get_version()` returns
  `"0.0.0"` and that the returned string has the expected length; exits with
  `error stop 1` and a `FAIL` message on mismatch, prints `PASS test_version`
  on success.

- **`VERSION` file** initialized to `0.0.0` at the repository root.

- **This changelog and `docs/ARCHITECTURE.md`** describing the module layout
  and the entry-point API.

### Documented exceptions

- **Entry-point module naming (approved).** The main library file is named
  `fortranNeuralNetwork.f90` and its module `mFortranNeuralNetwork`. This is a
  deliberate, human-approved deviation from two `AGENTS.md` style rules —
  "file name equals the module name it contains" and "modules are
  `snake_case`" — required for this entry-point module only. Reviewers should
  treat this naming as sanctioned and must not re-flag it; the exception
  applies solely to `src/fortranNeuralNetwork.f90` / `mFortranNeuralNetwork`
  and does not extend to future modules, which follow the standard rules.

### Notes on the toolchain (build-system adaptations)

Two verified adaptations to this host's tooling, recorded so future reviews
do not treat them as defects:

- **Module/USE dependency discovery uses `awk`, not `grep`.** `grep` builds on
  this host vary in behavior (build variants/locale), so `MODULE`/`USE` name
  discovery in the `Makefile` is done with `awk` (case folding via `tolower`),
  assuming the project's single-line `USE` statement style.
- **`-MMD`/`-MD` dependency files were dropped.** With this `gfortran`,
  `-MMD`/`-MD` force the C preprocessor on lowercase `.f90` files, which
  breaks compilation; dependencies are therefore resolved through the `awk`
  discovery above instead of compiler-generated depfiles.
