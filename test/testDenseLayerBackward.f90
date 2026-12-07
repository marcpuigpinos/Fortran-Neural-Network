! AI Generated
program testDenseLayerBackward
    !! Verify `DenseLayer%backward` implements the dense chain rule.
    !!
    !! Two complementary checks, one per activation configuration:
    !!
    !! * Affine layer (no owned activation): `d_w`, `d_b` and `delta_in` are
    !!   checked against hand-computed constants AND against central finite
    !!   differences of a scalar probe loss `L = delta_out . forward(x)` with
    !!   respect to every weight, every bias and every input entry.
    !! * Layer with an owned `Sigmoid`: the same finite-difference check, where
    !!   the numeric derivative of `forward` now contains the activation
    !!   derivative, so agreement proves the chain rule runs through the owned
    !!   activation. Sigmoid is used (not `Heaviside`, whose derivative is
    !!   identically zero and would make every gradient trivially 0).
    !!
    !! Hand-computed affine case (W = [[1, 2], [3, 4]], b = [0.5, -0.5],
    !! x = [1, -1], delta_out = [2, 3]):
    !!   z        = [-0.5, -1.5]
    !!   delta_z  = delta_out = [2, 3]          (identity activation)
    !!   d_w      = [[2*1, 2*-1], [3*1, 3*-1]]  = [[2, -2], [3, -3]]
    !!   d_b      = [2, 3]
    !!   delta_in = W' * delta_z = [1*2 + 3*3, 2*2 + 4*3] = [11, 16]
    !!
    !! Prints `PASS testDenseLayerBackward` on success; prints a
    !! `FAIL testDenseLayerBackward ...` message and aborts with
    !! `error stop 1` on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mActivations, only: Sigmoid
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testDenseLayerBackward'
    real(real64), parameter :: tol = 1.0e-13_real64  ! Absolute tolerance for the hand-computed case
    real(real64), parameter :: fd_tol = 1.0e-6_real64  ! Tolerance of the finite-difference check
    real(real64), parameter :: h = 1.0e-6_real64    ! Finite-difference step
    real(real64), parameter :: two_h = 2.0e-6_real64  ! Denominator 2*h of the central difference

    integer, parameter :: n_in = 2   ! Input dimension of the checked layer
    integer, parameter :: n_out = 2  ! Output dimension of the checked layer

    call check_affine_hand_computed()
    call check_gradient(activated = .false.)
    call check_gradient(activated = .true.)

    print '(A, 1X, A)', 'PASS', test_name

contains

    subroutine check_affine_hand_computed()
        !! Compare `backward` of an affine layer with the closed-form values.
        !!
        !! The expected matrix/vectors below are the hand derivation quoted in
        !! the program comment, so a transposed outer product or a missing
        !! activation-derivative branch shows up as a concrete number.
        type(DenseLayer) :: layer  ! Affine dense layer (no owned activation)

        real(real64), parameter :: x(n_in) = [1.0_real64, -1.0_real64]  ! Layer input
        real(real64), parameter :: delta_out(n_out) = [2.0_real64, 3.0_real64]  ! Upstream gradient
        real(real64) :: d_w(n_out, n_in)   ! Analytic dL/dW from `backward`
        real(real64) :: d_b(n_out)         ! Analytic dL/db from `backward`
        real(real64) :: delta_in(n_in)     ! Analytic dL/d(input) from `backward`

        call dense_init(layer, n_in, n_out)
        layer%weights(1, :) = [1.0_real64, 2.0_real64]
        layer%weights(2, :) = [3.0_real64, 4.0_real64]
        layer%bias = [0.5_real64, -0.5_real64]

        call layer%backward(x, delta_out, d_w, d_b, delta_in)

        if (.not. all(shape(d_w) == [n_out, n_in])) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'backward d_w does not have shape (n_out, n_in)'
            error stop 1
        end if
        if (size(d_b) /= n_out) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'backward d_b length does not equal n_out'
            error stop 1
        end if
        if (size(delta_in) /= n_in) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'backward delta_in length does not equal n_in'
            error stop 1
        end if

        if (any(abs(d_w - reshape([2.0_real64, 3.0_real64, -2.0_real64, -3.0_real64], &
            [n_out, n_in])) > tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'affine backward d_w does not match the hand-computed outer product'
            error stop 1
        end if
        if (any(abs(d_b - [2.0_real64, 3.0_real64]) > tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'affine backward d_b does not match delta_out (identity activation)'
            error stop 1
        end if
        if (any(abs(delta_in - [11.0_real64, 16.0_real64]) > tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'affine backward delta_in does not match W'' * delta_out'
            error stop 1
        end if
    end subroutine check_affine_hand_computed

    subroutine check_gradient(activated)
        !! Finite-difference gradient check of `backward`, with and without activation.
        !!
        !! The probe loss is L = delta_out . forward(x): its derivative with
        !! respect to any parameter p is exactly delta_out' (d forward / d p),
        !! which is what `d_w`, `d_b` and `delta_in` must equal. Central
        !! differences of the *forward* pass are used, so the check is
        !! independent of the backward implementation.
        logical, intent(in) :: activated  !! Attach an owned Sigmoid when true

        type(DenseLayer) :: layer  ! Dense layer under test (affine or activated)
        type(Sigmoid) :: sig        ! Activation attached when `activated` is true

        real(real64), parameter :: x(n_in) = [0.7_real64, -1.3_real64]  ! Layer input
        real(real64), parameter :: delta_out(n_out) = [1.5_real64, -0.5_real64]  ! Upstream gradient

        real(real64) :: d_w(n_out, n_in)   ! Analytic dL/dW from `backward`
        real(real64) :: d_b(n_out)         ! Analytic dL/db from `backward`
        real(real64) :: delta_in(n_in)     ! Analytic dL/d(input) from `backward`
        real(real64) :: num_w(n_out, n_in)  ! Numeric dL/dW
        real(real64) :: num_b(n_out)       ! Numeric dL/db
        real(real64) :: num_x(n_in)        ! Numeric dL/dx
        real(real64) :: saved_w(n_out, n_in)  ! Backup of the weights while perturbing
        real(real64) :: saved_b(n_out)     ! Backup of the bias while perturbing
        real(real64) :: probe_x(n_in)      ! Perturbed input
        real(real64) :: l_plus             ! Probe loss at parameter + h
        real(real64) :: l_minus            ! Probe loss at parameter - h
        integer :: i                       ! Output/input index
        integer :: j                       ! Input index

        ! The optional-argument branch is exactly what the two configurations
        ! differ in: `sig` present -> activated, absent -> pure affine.
        if (activated) then
            call dense_init(layer, n_in, n_out, sig)
        else
            call dense_init(layer, n_in, n_out)
        end if

        ! Non-zero parameters: with the zero-filling initialiser the layer
        ! would produce zero gradients everywhere and the check would be vacuous.
        layer%weights(1, :) = [0.8_real64, -0.4_real64]
        layer%weights(2, :) = [0.3_real64, 1.1_real64]
        layer%bias = [0.2_real64, -0.9_real64]

        call layer%backward(x, delta_out, d_w, d_b, delta_in)

        saved_w = layer%weights
        saved_b = layer%bias

        ! dL/dW: perturb one weight at a time around the fixed input.
        do j = 1, n_in
            do i = 1, n_out
                layer%weights(i, j) = saved_w(i, j) + h
                l_plus = probe_loss(layer, x, delta_out)
                layer%weights(i, j) = saved_w(i, j) - h
                l_minus = probe_loss(layer, x, delta_out)
                layer%weights(i, j) = saved_w(i, j)
                num_w(i, j) = (l_plus - l_minus) / two_h
            end do
        end do

        ! dL/db: the bias enters every output of the same neuron.
        do i = 1, n_out
            layer%bias(i) = saved_b(i) + h
            l_plus = probe_loss(layer, x, delta_out)
            layer%bias(i) = saved_b(i) - h
            l_minus = probe_loss(layer, x, delta_out)
            layer%bias(i) = saved_b(i)
            num_b(i) = (l_plus - l_minus) / two_h
        end do

        ! dL/dx: perturbing the input exercises the W' * delta_z chain.
        do i = 1, n_in
            probe_x = x
            probe_x(i) = probe_x(i) + h
            l_plus = probe_loss(layer, probe_x, delta_out)
            probe_x(i) = x(i) - h
            l_minus = probe_loss(layer, probe_x, delta_out)
            probe_x = x
            num_x(i) = (l_plus - l_minus) / two_h
        end do

        layer%weights = saved_w
        layer%bias = saved_b

        if (any(abs(num_w - d_w) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'backward d_w disagrees with the numeric derivative of forward'
            error stop 1
        end if
        if (any(abs(num_b - d_b) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'backward d_b disagrees with the numeric derivative of forward'
            error stop 1
        end if
        if (any(abs(num_x - delta_in) > fd_tol)) then
            print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
                'backward delta_in disagrees with the numeric derivative of forward'
            error stop 1
        end if
    end subroutine check_gradient

    pure function probe_loss(layer, x, delta_out) result(l)
        !! Scalar probe loss L = delta_out . forward(x) for the gradient check.
        !!
        !! Contracting the layer output with a fixed upstream gradient makes
        !! dL/dparameter = delta_out' (d forward / d parameter), i.e. exactly
        !! the quantities `backward` reports, for any owned activation.
        class(DenseLayer), intent(in) :: layer      !! Layer to evaluate
        real(real64), intent(in) :: x(:)            !! Input vector
        real(real64), intent(in) :: delta_out(:)    !! Fixed upstream gradient
        real(real64), allocatable :: a(:)           ! Layer output (allocatable by API)
        real(real64) :: l                           ! Scalar probe loss

        a = layer%forward(x)
        l = sum(delta_out * a)
    end function probe_loss

end program testDenseLayerBackward