! AI Generated
program testNetworkEmptyBackward
    !! Verify `network_backward` on an empty (zero-layer) network.
    !!
    !! A network initialised from a zero-length layer list has no parameters to
    !! differentiate, so the driver must NOT fail like `Network%forward` does:
    !! it returns a zero-length `grads` array, consistent with the
    !! `network_parameter_count` == 0 precedent for empty networks (see
    !! `testNetworkParamCount` / `testNetworkUninitParamCount`). The test also
    !! pins the contrast with the forward pass on the same network, which is a
    !! documented fail-fast — that part runs in a CHILD process (this program
    !! re-invokes itself with a `forward_child` argument and the parent asserts
    !! exit code 1), because the abort would otherwise kill the harness.
    !! Prints `PASS testNetworkEmptyBackward` on success; prints a
    !! `FAIL testNetworkEmptyBackward ...` message and aborts with
    !! `error stop 1` on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mLosses, only: MSELoss
    use mDenseLayer, only: DenseLayer
    use mNetwork, only: Network, network_init, network_backward, LayerGradient

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkEmptyBackward'
    integer, parameter :: expected_abort_code = 1  ! mNetwork fail-fast uses `error stop 1`
    integer, parameter :: no_abort_code = 9        ! Child sentinel when the abort did NOT fire

    type(Network) :: net                          ! Network with zero layers
    type(DenseLayer) :: none(0)                   ! Zero-length layer list
    type(MSELoss) :: loss                         ! Loss supplying (an unused) seed gradient
    type(LayerGradient), allocatable :: grads(:)  ! Expected to come back empty
    real(real64), allocatable :: y(:)             ! Never assigned: the forward pass must abort
    character(len=1024) :: self_path              ! argv[0]: this executable, used to re-invoke
    character(len=1200) :: cmd                    ! Command line that re-launches this program
    integer :: exitstat                           ! Exit status of the re-invoked child

    if (command_argument_count() >= 1) then
        ! ---- child mode: the forward pass on the empty network must abort ----
        call network_init(net, none)
        y = net%forward([1.0_real64])
        print '(A, 1X, A)', 'CHILD', 'expected fail-fast abort did not occur'
        error stop no_abort_code
    end if

    ! ---- main mode: an empty network differentiates into zero gradients ----
    call network_init(net, none)
    if (net%parameter_count() /= 0) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'parameter_count of the empty network is not 0'
        error stop 1
    end if

    call network_backward(net, [1.0_real64], [0.0_real64], loss, grads)
    if (size(grads) /= 0) then
        print '(A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
            'network_backward on an empty network returned a non-empty grads (size)', size(grads)
        error stop 1
    end if

    ! ---- contrast: the forward pass on the same empty network aborts ----
    call get_command_argument(0, self_path)
    cmd = "'"//trim(self_path)//"' forward_child"
    call execute_command_line(cmd, exitstat=exitstat)
    if (exitstat /= expected_abort_code) then
        print '(A, 1X, A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
            'forward on the empty network did not abort with code 1 (child exit)', exitstat
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testNetworkEmptyBackward