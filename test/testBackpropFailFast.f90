! AI Generated
program testBackpropFailFast
    !! Verify the backpropagation fail-fast paths abort with `error stop 1`.
    !!
    !! Four documented aborts, each checked in a CHILD process because the
    !! abort would otherwise kill the test harness (the same self-reinvocation
    !! convention as `testNetworkInputMismatch`):
    !!
    !! * `mse_value`  — `MSELoss%value` with y_pred/y_true of different sizes.
    !! * `mse_grad`   — `MSELoss%gradient` with mismatched sizes.
    !! * `driver`     — `network_backward` whose `y_true` length differs from
    !!                   the network's output size.
    !! * `uninit`     — `network_backward` on a network that was never
    !!                   initialised (no layer storage at all).
    !!
    !! The parent re-invokes this program once per case and requires exit code
    !! 1 for each; a child that does not abort stops with the distinct sentinel
    !! 9, so "aborted as required" is told apart from "failed to abort" and from
    !! "child never launched" (e.g. 127).
    !! Prints `PASS testBackpropFailFast` on success; prints a
    !! `FAIL testBackpropFailFast ...` message and aborts with `error stop 1`.

    use, intrinsic :: iso_fortran_env, only: real64
    use mDenseLayer, only: DenseLayer, dense_init
    use mLosses, only: MSELoss
    use mNetwork, only: Network, network_init, network_backward, LayerGradient

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testBackpropFailFast'
    integer, parameter :: expected_abort_code = 1  ! Library fail-fast uses `error stop 1`
    integer, parameter :: no_abort_code = 9        ! Child sentinel when the abort did NOT fire

    character(len=32) :: cases(4)  ! Child case names, in the order the parent checks them
    character(len=1024) :: self_path  ! argv[0]: path to this executable, used to re-invoke
    character(len=1200) :: cmd        ! Command line that re-launches this program as the child
    integer :: exitstat               ! Exit status of the re-invoked child
    integer :: k                      ! Index over the cases

    cases = [character(len=32) :: 'mse_value', 'mse_grad', 'driver', 'uninit']

    if (command_argument_count() >= 1) then
        ! ---- child mode: run exactly the case named in argv(1) ----
        call get_command_argument(1, cmd)
        select case (trim(cmd))
        case ('mse_value')
            call run_mse_value_mismatch()
        case ('mse_grad')
            call run_mse_gradient_mismatch()
        case ('driver')
            call run_driver_target_mismatch()
        case ('uninit')
            call run_uninit_backward()
        case default
            print '(A, 1X, A)', 'CHILD', 'unknown case, nothing to abort on'
            error stop no_abort_code
        end select
        ! Reaching here means the library did not abort: report distinctly.
        print '(A, 1X, A)', 'CHILD', 'expected fail-fast abort did not occur'
        error stop no_abort_code
    end if

    ! ---- parent mode: every case must abort with code 1 ----
    call get_command_argument(0, self_path)
    do k = 1, size(cases)
        cmd = "'"//trim(self_path)//"' "//trim(cases(k))
        call execute_command_line(cmd, exitstat=exitstat)
        if (exitstat /= expected_abort_code) then
            print '(A, 1X, A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
                'case did not abort with code 1 (child exit):', trim(cases(k)), exitstat
            error stop 1
        end if
    end do

    print '(A, 1X, A)', 'PASS', test_name

contains

    subroutine run_mse_value_mismatch()
        !! Evaluate `MSELoss%value` with mismatched prediction/target sizes.
        type(MSELoss) :: loss  ! Stateless loss under test
        real(real64) :: v      ! Loss value; never assigned, the call must abort

        ! Sizes 2 and 3: the shape check must fire before any arithmetic.
        v = loss%value([1.0_real64, 2.0_real64], [1.0_real64, 2.0_real64, 3.0_real64])
    end subroutine run_mse_value_mismatch

    subroutine run_mse_gradient_mismatch()
        !! Evaluate `MSELoss%gradient` with mismatched prediction/target sizes.
        type(MSELoss) :: loss  ! Stateless loss under test
        real(real64), allocatable :: g(:)  ! Assignment target for the gradient binding

        ! Zero-length allocation: `mse_gradient` aborts on the shape check before
        ! returning, so `g` is never written or read. The allocation only gives
        ! the allocatable a defined descriptor, which is what gfortran reads when
        ! it code-generates `g = ...`; without it -Wall reports `g.dim[0].lbound`
        ! and `g.dim[0].ubound` as used uninitialized.
        allocate (g(0))
        g = loss%gradient([1.0_real64, 2.0_real64, 3.0_real64], [0.0_real64, 0.0_real64])
    end subroutine run_mse_gradient_mismatch

    subroutine run_driver_target_mismatch()
        !! Call `network_backward` with a target longer than the output.
        type(DenseLayer) :: layers(1)  ! Single 2 -> 1 dense layer
        type(Network) :: net           ! Network with one output value
        type(MSELoss) :: loss          ! Loss supplying the seed gradient
        type(LayerGradient), allocatable :: grads(:)  ! Driver output, never filled

        call dense_init(layers(1), 2, 1)
        call network_init(net, layers)
        ! The network outputs 1 value; a 2-entry target must be rejected.
        call network_backward(net, [1.0_real64, 1.0_real64], [0.0_real64, 0.0_real64], loss, grads)
    end subroutine run_driver_target_mismatch

    subroutine run_uninit_backward()
        !! Call `network_backward` on a network that was never initialised.
        type(Network) :: net            ! Declared but never passed to network_init
        type(MSELoss) :: loss           ! Loss supplying the seed gradient
        type(LayerGradient), allocatable :: grads(:)  ! Driver output, never filled

        ! Give `grads` a (zero-length) allocation up front: the driver must abort
        ! before touching it, and pre-allocating keeps the compiler from
        ! warning about its bounds being read while unallocated.
        allocate (grads(0))

        ! `net` has no layer storage: the driver must reject it outright.
        call network_backward(net, [1.0_real64], [0.0_real64], loss, grads)
    end subroutine run_uninit_backward

end program testBackpropFailFast