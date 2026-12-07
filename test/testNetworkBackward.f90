! AI Generated
program testNetworkBackward
    !! Verify `network_backward` on a hand-computed stack and by gradient check.
    !!
    !! Two independent checks of the driver:
    !!
    !! * A tiny affine 2 -> 1 -> 1 network compared against closed-form
    !!   gradients derived by hand (see the derivation below), which also pins
    !!   the input -> output ordering of `grads` (the 2x1 entry is layer 1 and
    !!   the 1x1 entry is layer 2) and the accessor shapes of `LayerGradient`.
    !! * A 2 -> 2 -> 1 network with an owned ReLU on layer 1, whose analytic
    !!   gradients are compared against central finite differences of the whole
    !!   network's MSE loss with respect to every weight and bias. This is the
    !!   check that catches a broken `delta_in` hand-off between layers, which
    !!   the single-layer case cannot see. Weights are chosen so the ReLU
    !!   pre-activations stay strictly positive (derivative 1 on both sides),
    !!   so the numeric difference is smooth at the test point.
    !!
    !! Hand derivation for the affine 2 -> 1 -> 1 network with
    !! W1 = [[2], [3]], b1 = [1], W2 = [[4]], b2 = [5], x = [1, 1],
    !! y_true = [0]:
    !!   z1 = 2*1 + 3*1 + 1 = 6          -> a1 = 6
    !!   z2 = 4*6 + 5 = 29               -> y_pred = 29
    !!   seed = 2*(29 - 0)/1 = 58        (MSELoss gradient, n = 1)
    !!   layer 2: d_w = 58 * a1 = [348], d_b = [58],
    !!            delta_in = 4 * 58 = [232]
    !!   layer 1: d_w = 232 * x = [[232], [232]], d_b = [232]
    !!
    !! Prints `PASS testNetworkBackward` on success; prints a
    !! `FAIL testNetworkBackward ...` message and aborts with `error stop 1`
    !! on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mActivations, only: ReLU
    use mDenseLayer, only: DenseLayer, dense_init
    use mLosses, only: MSELoss
    use mNetwork, only: Network, network_init, network_backward, LayerGradient

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkBackward'
    real(real64), parameter :: tol = 1.0e-12_real64  ! Tolerance for the hand-computed gradients
    real(real64), parameter :: fd_tol = 1.0e-5_real64  ! Tolerance of the finite-difference check

    call check_hand_computed()
    call check_gradient_through_stack()

    print '(A, 1X, A)', 'PASS', test_name

contains

    subroutine check_hand_computed()
        !! Compare the driver's gradients with the closed-form values derived by hand.
        type(DenseLayer) :: layers(2)                 ! Caller stack: 2 -> 1 and 1 -> 1
        type(Network) :: net                          ! Owning copy of that stack
        type(MSELoss) :: loss                         ! Seed gradient provider (n = 1)
        type(LayerGradient), allocatable :: grads(:)  ! Driver output, input -> output
        real(real64) :: x(2) = [1.0_real64, 1.0_real64]  ! Single input example
        real(real64) :: y_true(1) = [0.0_real64]      ! Target for the single output
        real(real64), allocatable :: w1(:,:)          ! Copy of layer 1 dL/dW
        real(real64), allocatable :: b1(:)            ! Copy of layer 1 dL/db
        real(real64), allocatable :: w2(:,:)          ! Copy of layer 2 dL/dW
        real(real64), allocatable :: b2(:)            ! Copy of layer 2 dL/db
        real(real64), allocatable :: y(:)             ! Prediction, for the forward sanity check

        call dense_init(layers(1), 2, 1)
        call dense_init(layers(2), 1, 1)
        layers(1)%weights = reshape([2.0_real64, 3.0_real64], [1, 2])
        layers(1)%bias = [1.0_real64]
        layers(2)%weights = reshape([4.0_real64], [1, 1])
        layers(2)%bias = [5.0_real64]
        call network_init(net, layers)

        ! Forward sanity: the hand derivation assumes y_pred = 29.
        y = net%forward(x)
        if (abs(y(1) - 29.0_real64) > tol) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'forward of the hand-computed network is not 29'
            error stop 1
        end if

        call network_backward(net, x, y_true, loss, grads)

        if (size(grads) /= 2) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'network_backward did not return one gradient entry per layer'
            error stop 1
        end if

        w1 = grads(1)%weights()
        b1 = grads(1)%bias()
        w2 = grads(2)%weights()
        b2 = grads(2)%bias()

        ! Shapes and ordering: grads(1) is the 2-input layer, grads(2) the 1-input one.
        if (.not. all(shape(w1) == [1, 2])) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'grads(1)%weights is not shaped (n_out = 1, n_in = 2)'
            error stop 1
        end if
        if (size(b1) /= 1 .or. .not. all(shape(w2) == [1, 1]) .or. size(b2) /= 1) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'grads entries do not match the per-layer dimensions'
            error stop 1
        end if

        if (abs(w1(1, 1) - 232.0_real64) > tol .or. abs(w1(1, 2) - 232.0_real64) > tol) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 1 dL/dW is not 232 * x (seed 232 chained through W2)'
            error stop 1
        end if
        if (abs(b1(1) - 232.0_real64) > tol) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 1 dL/db is not the chained delta_in (232)'
            error stop 1
        end if
        if (abs(w2(1, 1) - 348.0_real64) > tol) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 2 dL/dW is not 58 * a1 = 348'
            error stop 1
        end if
        if (abs(b2(1) - 58.0_real64) > tol) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 2 dL/db is not the loss seed 58'
            error stop 1
        end if
    end subroutine check_hand_computed

    subroutine check_gradient_through_stack()
        !! Gradient-check a two-layer ReLU network against the MSE loss.
        !!
        !! The caller's layer objects are perturbed one parameter at a time and
        !! the network is re-built for each evaluation, because `Network` owns
        !! deep copies and exposes no way to reach its parameters.
        type(DenseLayer) :: layers(2)          ! Caller-owned stack: 2 -> 2 (ReLU) and 2 -> 1
        type(Network) :: net                   ! Network rebuilt from `layers` per evaluation
        type(MSELoss) :: loss                  ! Loss whose gradient seeds the backward walk
        type(ReLU) :: relu_act                 ! Owned activation of layer 1
        type(LayerGradient), allocatable :: grads(:)  ! Analytic gradients under test
        real(real64) :: x(2) = [1.0_real64, 2.0_real64]  ! Input example
        real(real64) :: y_true(1) = [1.0_real64]  ! Target of the single output

        real(real64) :: w1(2, 2)  ! Layer 1 weights (backup and reference)
        real(real64) :: b1(2)     ! Layer 1 bias
        real(real64) :: w2(1, 2)  ! Layer 2 weights
        real(real64) :: b2(1)     ! Layer 2 bias

        real(real64) :: num_w1(2, 2)  ! Numeric dL/dW of layer 1
        real(real64) :: num_b1(2)     ! Numeric dL/db of layer 1
        real(real64) :: num_w2(1, 2)  ! Numeric dL/dW of layer 2
        real(real64) :: num_b2(1)     ! Numeric dL/db of layer 2
        real(real64) :: l_plus        ! Loss at parameter + h
        real(real64) :: l_minus       ! Loss at parameter - h
        integer :: i                  ! Output index
        integer :: j                  ! Input index
        real(real64), parameter :: h = 1.0e-6_real64  ! Finite-difference step
        real(real64), parameter :: two_h = 2.0e-6_real64  ! Denominator 2*h

        call dense_init(layers(1), 2, 2, relu_act)
        call dense_init(layers(2), 2, 1)
        ! Chosen so the layer-1 pre-activations are z = [3, 3] > 0: the ReLU
        ! derivative is 1 in a neighbourhood of the test point, so the numeric
        ! difference is a valid second-order estimate of the analytic gradient.
        layers(1)%weights = reshape([1.0_real64, 0.5_real64, 0.5_real64, 1.0_real64], [2, 2])
        layers(1)%bias = [1.0_real64, 0.5_real64]
        layers(2)%weights = reshape([1.0_real64, -2.0_real64], [1, 2])
        layers(2)%bias = [0.5_real64]

        w1 = layers(1)%weights
        b1 = layers(1)%bias
        w2 = layers(2)%weights
        b2 = layers(2)%bias

        call network_init(net, layers)
        call network_backward(net, x, y_true, loss, grads)

        if (size(grads) /= 2) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'gradient-check network did not yield one gradient per layer'
            error stop 1
        end if

        ! Every perturbation group must start from the exact reference
        ! parameters: each loop leaves the last entry it touched offset by -h,
        ! and a leaked offset would bias the derivative measured by the next
        ! group (a first-order contamination of order h).
        ! --- layer 1: perturb each of its 2x2 weights ---
        do j = 1, 2
            do i = 1, 2
                layers(1)%weights = w1
                layers(1)%weights(i, j) = w1(i, j) + h
                l_plus = loss_of(layers, x, y_true)
                layers(1)%weights = w1
                layers(1)%weights(i, j) = w1(i, j) - h
                l_minus = loss_of(layers, x, y_true)
                num_w1(i, j) = (l_plus - l_minus) / two_h
            end do
        end do
        do i = 1, 2
            layers(1)%weights = w1
            layers(1)%bias = b1
            layers(1)%bias(i) = b1(i) + h
            l_plus = loss_of(layers, x, y_true)
            layers(1)%bias = b1
            layers(1)%bias(i) = b1(i) - h
            l_minus = loss_of(layers, x, y_true)
            num_b1(i) = (l_plus - l_minus) / two_h
        end do

        ! --- layer 2: perturb its 1x2 weights and its bias ---
        do j = 1, 2
            layers(1)%weights = w1
            layers(1)%bias = b1
            layers(2)%weights = w2
            layers(2)%weights(1, j) = w2(1, j) + h
            l_plus = loss_of(layers, x, y_true)
            layers(2)%weights = w2
            layers(2)%weights(1, j) = w2(1, j) - h
            l_minus = loss_of(layers, x, y_true)
            num_w2(1, j) = (l_plus - l_minus) / two_h
        end do
        layers(1)%weights = w1
        layers(1)%bias = b1
        layers(2)%weights = w2
        layers(2)%bias = b2
        layers(2)%bias(1) = b2(1) + h
        l_plus = loss_of(layers, x, y_true)
        layers(2)%bias = b2
        layers(2)%bias(1) = b2(1) - h
        l_minus = loss_of(layers, x, y_true)
        num_b2(1) = (l_plus - l_minus) / two_h

        ! Restore the reference parameters before the final comparison pass.
        layers(1)%weights = w1
        layers(1)%bias = b1
        layers(2)%weights = w2
        layers(2)%bias = b2

        if (any(abs(num_w1 - grads(1)%weights()) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 1 dL/dW disagrees with the numeric derivative of the network loss'
            error stop 1
        end if
        if (any(abs(num_b1 - grads(1)%bias()) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 1 dL/db disagrees with the numeric derivative of the network loss'
            error stop 1
        end if
        if (any(abs(num_w2 - grads(2)%weights()) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 2 dL/dW disagrees with the numeric derivative of the network loss'
            error stop 1
        end if
        if (any(abs(num_b2 - grads(2)%bias()) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 2 dL/db disagrees with the numeric derivative of the network loss'
            error stop 1
        end if

        ! The analytic gradients must not be trivially zero, otherwise every
        ! comparison above would pass on a broken backward pass.
        if (all(abs(grads(1)%weights()) < tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'layer 1 gradient is identically zero (vacuous gradient check)'
            error stop 1
        end if
    end subroutine check_gradient_through_stack

    function loss_of(layers, x, y_true) result(l)
        !! Mean squared error of the network built from `layers` on one example.
        !!
        !! Re-building the network per call is deliberate: `Network` owns deep
        !! copies of the layers, so perturbing the caller's objects only shows
        !! up in the loss after a fresh `network_init`.
        type(DenseLayer), intent(in) :: layers(:)  !! Layer stack to evaluate
        real(real64), intent(in) :: x(:)           !! Input example
        real(real64), intent(in) :: y_true(:)      !! Target vector
        type(Network) :: net                       ! Temporary owning network
        type(MSELoss) :: loss                      ! Loss evaluated on the prediction
        real(real64), allocatable :: y(:)          ! Network prediction
        real(real64) :: l                          ! Scalar loss value

        call network_init(net, layers)
        y = net%forward(x)
        l = loss%value(y, y_true)
    end function loss_of

end program testNetworkBackward