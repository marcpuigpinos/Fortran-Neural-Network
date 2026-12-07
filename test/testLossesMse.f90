! AI Generated
program testLossesMse
    !! Verify `MSELoss%value` / `MSELoss%gradient` numerically.
    !!
    !! Three angles on the same loss, because the value/gradient pairing is the
    !! invariant backpropagation depends on:
    !!
    !! 1. `value` on hand-computed inputs: with y_pred = [1, 2, 3] and
    !!    y_true = [1, 2, 5] the component errors are [0, 0, -2], so
    !!    L = (0 + 0 + 4)/3 = 4/3.
    !! 2. `gradient` on the same inputs against the closed form
    !!    dL/dy_pred = 2*(y_pred - y_true)/n = [0, 0, -4/3].
    !! 3. A gradient check: every entry of `gradient` against a central finite
    !!    difference of `value` (step `h`), which must agree to the
    !!    second-order accuracy of that difference.
    !!
    !! The empty-prediction edge case is pinned too: `n == 0` must give
    !! `value == 0.0` (never a NaN from 0/0) and a zero-length gradient.
    !! Prints `PASS testLossesMse` on success; prints a
    !! `FAIL testLossesMse ...` message and aborts with `error stop 1` on any
    !! mismatch. The shape-mismatch fail-fast of both bindings is covered
    !! separately by `testBackpropFailFast` (it needs a child process).

    use, intrinsic :: iso_fortran_env, only: real64
    use mLosses, only: MSELoss

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testLossesMse'
    real(real64), parameter :: tol = 1.0e-13_real64  ! Absolute tolerance for the closed-form checks
    real(real64), parameter :: fd_tol = 1.0e-7_real64  ! Tolerance of a central-difference check
    real(real64), parameter :: h = 1.0e-6_real64    ! FD step (accurate but not roundoff-limited)
    real(real64), parameter :: two_h = 2.0e-6_real64  ! Denominator 2*h of the central difference
    real(real64), parameter :: two_thirds = 2.0_real64 / 3.0_real64  ! The 2/n factor for n = 3

    integer, parameter :: n = 3  ! Number of prediction components in the hand-computed case

    type(MSELoss) :: loss                              ! Stateless loss under test
    real(real64) :: y_pred(n) = [1.0_real64, 2.0_real64, 3.0_real64]  ! Prediction, one entry wrong
    real(real64) :: y_true(n) = [1.0_real64, 2.0_real64, 5.0_real64]  ! Target: error [0, 0, -2]
    real(real64) :: expected_value                     ! Hand-computed mean squared error 4/3
    real(real64) :: expected_grad(n)                   ! Closed form 2*(y_pred - y_true)/n
    real(real64) :: grad(n)                            ! Gradient reported by the loss
    real(real64) :: num_grad(n)                        ! Central-difference gradient of `value`
    real(real64) :: probe(n)                           ! Perturbed copy of `y_pred` for the FD check
    real(real64) :: value                              ! Loss value at a perturbed prediction
    real(real64) :: empty_pred(0)                      ! Empty prediction (n == 0 edge case)
    real(real64) :: empty_value                        ! Loss value of the empty prediction
    real(real64), allocatable :: empty_grad(:)         ! Gradient of the empty prediction
    integer :: i                                       ! Component index

    ! ---- 1. value on the hand-computed inputs ----
    ! errors [0, 0, -2] -> sum of squares 4 -> mean over n = 3 is 4/3.
    expected_value = 4.0_real64 / 3.0_real64
    value = loss%value(y_pred, y_true)
    if (abs(value - expected_value) > tol) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'MSELoss%value does not match the hand-computed 4/3'
        error stop 1
    end if

    ! A loss must never report a negative cost: the quadratic form is
    ! non-negative by construction, so a sign slip is a real bug.
    if (value < 0.0_real64) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'MSELoss%value returned a negative cost'
        error stop 1
    end if

    ! ---- 2. gradient on the same inputs, closed form ----
    ! 2/n = 2/3 applied to the errors [0, 0, -2] gives [0, 0, -4/3].
    expected_grad = [(two_thirds * (y_pred(i) - y_true(i)), i = 1, n)]
    grad = loss%gradient(y_pred, y_true)
    if (any(abs(grad - expected_grad) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'MSELoss%gradient does not match 2*(y_pred - y_true)/n'
        error stop 1
    end if

    ! ---- 3. gradient check: analytic gradient vs central differences ----
    ! (L(p + h e_i) - L(p - h e_i)) / (2h) must reproduce `gradient`; that is
    ! the invariant that lets the driver seed the output layer with a true
    ! dL/dy_pred.
    do i = 1, n
        probe = y_pred
        probe(i) = probe(i) + h
        value = loss%value(probe, y_true)
        probe(i) = probe(i) - two_h
        num_grad(i) = (value - loss%value(probe, y_true)) / two_h
        probe(i) = probe(i) + h
    end do
    if (any(abs(num_grad - grad) > fd_tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'MSELoss%gradient disagrees with central differences of value'
        error stop 1
    end if

    ! ---- 4. empty-prediction edge case (n == 0) ----
    empty_grad = loss%gradient(empty_pred, empty_pred)
    if (size(empty_grad) /= 0) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'MSELoss%gradient of an empty prediction is not empty'
        error stop 1
    end if
    ! Compared against the tolerance, never with `/=`: an exact test on a real
    ! would be both a -Wcompare-reals warning and brittle for no gain.
    empty_value = loss%value(empty_pred, empty_pred)
    if (abs(empty_value - 0.0_real64) > tol) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'MSELoss%value of an empty prediction is not 0.0 (0/0 guard)'
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testLossesMse