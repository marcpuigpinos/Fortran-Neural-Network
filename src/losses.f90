! AI Generated
module mLosses
    !! Loss functions for training a dense neural network.
    !!
    !! This module provides the loss abstraction and the first concrete loss,
    !! mirroring the pattern of `mActivations`: an abstract `Loss` base with
    !! deferred `value`/`gradient` bindings and stateless concrete extensions
    !! in the same module. The value/derivative pairing is what backpropagation
    !! needs (`docs/NEURAL_NETWORK_THEORY.md` section 3.1): a scalar cost
    !! `L(y_pred, y_true)` to report and the seed gradient `dL/dy_pred` that the
    !! network backward driver hands to the last layer.
    !!
    !! The bindings are stateless — nothing here mutates and no optimizer state
    !! lives in this module (see `mOptimizers`, where the only mutation of the
    !! library happens) — but they are deliberately NOT `pure`, unlike
    !! `Activation%fn` / `Activation%deriv`.
    !!
    !! Deviation note (fail-fast needs an impure procedure): the shape check of
    !! the `MSELoss` implementations aborts inline with `error stop` on a shape
    !! mismatch between `y_pred` and `y_true`. Fortran 2018 forbids an `ERROR
    !! STOP` statement inside a `PURE` procedure (gfortran rejects it even with
    !! `-std=f2008`), so the `value`/`gradient` bindings and their
    !! implementations cannot be declared `pure` while fail-fast error
    !! reporting is required. This is a deliberate deviation from the "pure
    !! bindings" wording of `features/20261207_01_backprop-loss.md` until the
    !! error-model feature lands: both are then expected to return a status
    !! code instead of aborting, which will let the `pure` prefix come back.
    !! It is the same deliberate exception to the "no abort inside the library"
    !! rule (and to the `ierr`/`last_error` status-code model of
    !! `docs/memory/API_DESIGN.md` section 6) that `mNetwork` applies in
    !! `network_backward`: a shape mismatch has no sane value to return,
    !! Fortran has no exceptions to catch, and the mismatch is reported
    !! immediately rather than being computed on.
    !!
    !! Naming note: the result of `value` is called `loss_value`, not `loss`,
    !! because a dummy or result name that is identical (ignoring case) to an
    !! imported or host-derived-type name breaks gfortran's resolution of the
    !! type (`Loss` here). `mDenseLayer` (`act`) and `mNetwork` (`loss_fn`)
    !! apply the same rule to their own dummies.
    !!
    !! Design note (scope): single-example scope only, like the rest of the
    !! library. Batch aggregation (averaging the loss over a mini-batch and
    !! summing the per-example gradients) belongs to the training-loop
    !! feature, not to a loss. Further losses (cross-entropy, ...) and the
    !! typed `LOSS_*` dispatch constants are deferred features; no
    !! dispatch-kind constant is declared here, exactly as `mOptimizers` and
    !! `mActivations` carry no `OPT_*`/`ACT_*` constants.
    !!
    !! @author Fortran-Neural-Network project
    !! @version 0.6.0
    !! @license MIT

    use, intrinsic :: iso_fortran_env, only: real64

    implicit none

    private

    public :: Loss
    public :: MSELoss

    ! Factor 2 of the mean-squared-error derivative; a named constant rather
    ! than a literal so the formula reads as "2 * error / n".
    real(real64), parameter :: two = 2.0_real64

    !! Abstract base for loss functions.
    !!
    !! A concrete extension supplies two deferred bindings: `value` (the
    !! scalar cost of a prediction against its target) and `gradient` (the
    !! derivative of that cost with respect to the prediction, which is the
    !! seed `dL/dy_pred` for backpropagation). The base holds no state; all
    !! loss-specific data would live in the concrete extensions.
    type, abstract :: Loss
    contains
        procedure(loss_value_interface), deferred :: value     !! Scalar loss value
        procedure(loss_gradient_interface), deferred :: gradient  !! Seed gradient dL/dy_pred
    end type Loss

    !! Contract for evaluating a loss value (see `Loss%value`).
    !!
    !! Declared after `Loss` so its `class(Loss)` dummy resolves; the
    !! reference to this interface in the type-binding above is an allowed
    !! forward reference for a type-bound procedure (same pattern used in
    !! `mActivations` and `mOptimizers`).
    !!
    !! `y_pred` and `y_true` must have the same shape: a mismatch is a caller
    !! error, and the concrete implementations fail fast on it instead of
    !! subtracting non-conforming arrays.
    !!
    !! Not `pure`: the fail-fast `ERROR STOP` on a shape mismatch is not
    !! allowed in a pure procedure (see the module comment), so the interface
    !! — like the binding it implements — is impure.
    abstract interface
        function loss_value_interface(self, y_pred, y_true) result(loss_value)
            !! Scalar cost L(y_pred, y_true) (see `Loss%value`).
            import :: Loss, real64
            implicit none
            class(Loss), intent(in) :: self           !! The loss applied (state unused)
            real(real64), intent(in) :: y_pred(:)     !! Predicted output vector
            real(real64), intent(in) :: y_true(:)     !! Target vector (same shape as `y_pred`)
            real(real64) :: loss_value                !! Scalar loss value, non-negative
        end function loss_value_interface
    end interface

    !! Contract for evaluating the loss gradient (see `Loss%gradient`).
    !!
    !! Declared after `Loss` for the same forward-reference reason. The
    !! result carries the shape of `y_pred` (declared with `size(y_pred)`, so
    !! the implementation cannot return a vector of the wrong length by
    !! accident) and is the seed the backward pass multiplies through the
    !! output layer.
    !!
    !! Not `pure`, for the same `ERROR STOP` reason as
    !! `loss_value_interface`.
    abstract interface
        function loss_gradient_interface(self, y_pred, y_true) result(dL)
            !! Seed gradient dL/dy_pred, same shape as `y_pred` (see `Loss%gradient`).
            import :: Loss, real64
            implicit none
            class(Loss), intent(in) :: self           !! The loss differentiated (state unused)
            real(real64), intent(in) :: y_pred(:)     !! Predicted output vector
            real(real64), intent(in) :: y_true(:)     !! Target vector (same shape as `y_pred`)
            real(real64) :: dL(size(y_pred))          !! dL/dy_pred, element per prediction
        end function loss_gradient_interface
    end interface

    !! Mean squared error: L = mean((y_pred - y_true)^2).
    !!
    !! The quadratic regression loss of `docs/NEURAL_NETWORK_THEORY.md`
    !! section 3.1, averaged over the components of the prediction. Note the
    !! library variant is the plain mean (no 1/2 factor), so the derivative
    !! keeps the 2: `dL/dy_pred = 2*(y_pred - y_true)/n`. It is the gradient
    !! of `value` by construction, which is what makes the finite-difference
    !! gradient check of a single example pass.
    !!
    !! The loss is stateless, so no constructor is needed (same rationale as
    !! the stateless activations and plain gradient descent).
    type, extends(Loss) :: MSELoss
    contains
        procedure :: value => mse_value       !! Evaluate the mean squared error
        procedure :: gradient => mse_gradient  !! Evaluate its derivative
    end type MSELoss

contains

    function mse_value(self, y_pred, y_true) result(loss_value)
        !! Evaluate the mean squared error L = mean((y_pred - y_true)^2).
        !!
        !! Squared component-wise errors averaged over the `n` components of
        !! the prediction. `n == 0` (no components at all) is defined as 0
        !! rather than 0/0, so an empty prediction cannot produce a NaN.
        !! Stateless — it never writes through `self` or any module state —
        !! but NOT `pure`, because the shape mismatch below aborts with
        !! `ERROR STOP`, which is forbidden in a pure procedure (see the
        !! module comment). `self` is required by the deferred-binding
        !! contract but carries no state here.
        ! `self` is intentionally unused here: MSELoss is stateless, but the
        ! deferred binding contract requires the dummy (declared as the
        ! extending type, as an override of a deferred binding demands).
        class(MSELoss), intent(in) :: self  !! This loss (state unused)
        real(real64), intent(in) :: y_pred(:)  !! Predicted output vector
        real(real64), intent(in) :: y_true(:)  !! Target vector (same shape as `y_pred`)
        real(real64) :: loss_value              !! Mean squared error

        integer :: n  ! Number of components averaged over

        ! Fail fast with a constant-message `error stop`: no I/O and no impure
        ! helper needed. This is why the function cannot be `pure` (see the
        ! module comment), so the fatal branch is reported before any arithmetic
        ! rather than being computed on.
        if (size(y_pred) /= size(y_true)) error stop &
            'mLosses error: MSELoss%value shape mismatch, y_pred and ' // &
            'y_true must have the same number of entries'

        n = size(y_pred)
        if (n == 0) then
            loss_value = 0.0_real64
            return
        end if

        loss_value = sum((y_pred - y_true) * (y_pred - y_true)) / real(n, real64)
    end function mse_value

    function mse_gradient(self, y_pred, y_true) result(dL)
        !! Evaluate the mean squared error derivative dL/dy_pred = 2*(err)/n.
        !!
        !! The exact derivative of `mse_value` with respect to the
        !! prediction: each component's error is scaled by 2/n. Because it is
        !! the true derivative of `value`, a finite-difference (gradient)
        !! check on a single example agrees with it to the step size, which
        !! is the invariant this pairing must preserve.
        !!
        !! An empty prediction (`n == 0`) yields an empty gradient; there is
        !! no 0/0 case because the result has no components to scale.
        !! Stateless, but not `pure` for the same `ERROR STOP` reason as
        !! `mse_value` (see the module comment).
        ! `self` is intentionally unused here: MSELoss is stateless, but the
        ! deferred binding contract requires the dummy (declared as the
        ! extending type, as an override of a deferred binding demands).
        class(MSELoss), intent(in) :: self     !! This loss (state unused)
        real(real64), intent(in) :: y_pred(:)  !! Predicted output vector
        real(real64), intent(in) :: y_true(:)  !! Target vector (same shape as `y_pred`)
        real(real64) :: dL(size(y_pred))       !! dL/dy_pred, same shape as `y_pred`

        real(real64) :: err(size(y_pred))  ! Component-wise error y_pred - y_true
        integer :: n                       ! Number of components averaged over

        ! Same fail-fast as `mse_value`: a constant-message `error stop`, and
        ! the reason this binding cannot be `pure`.
        if (size(y_pred) /= size(y_true)) error stop &
            'mLosses error: MSELoss%gradient shape mismatch, y_pred and ' // &
            'y_true must have the same number of entries'

        n = size(y_pred)
        if (n == 0) return

        err = y_pred - y_true
        dL = two * err / real(n, real64)
    end function mse_gradient

end module mLosses