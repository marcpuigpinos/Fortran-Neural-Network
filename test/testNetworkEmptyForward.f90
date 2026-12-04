! AI Generated
program testNetworkEmptyForward
    !! Verify `Network%forward` fails fast on an empty (zero-layer) network.
    !!
    !! A network initialised from a zero-length layer list holds no layers, so
    !! pushing any vector through it must abort with `mNetwork`'s fail-fast
    !! `error stop 1` instead of dereferencing a non-existent first layer. The
    !! abort would kill the harness, so the offending pass runs in a CHILD
    !! process that this program re-invokes with a `child` argument; the parent
    !! asserts the child exited with code 1. A child that unexpectedly does not
    !! abort stops with a distinct sentinel (9), keeping "aborted correctly"
    !! apart from "failed to abort" or "child never launched". This
    !! self-reinvocation convention exists because the fpm/Makefile harness
    !! requires every `test*.f90` to exit 0 and has no expected-abort support.
    !! Prints `PASS testNetworkEmptyForward` on success; prints a
    !! `FAIL testNetworkEmptyForward ...` message and aborts with
    !! `error stop 1` when the child did not abort with code 1.

    use, intrinsic :: iso_fortran_env, only: real64
    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkEmptyForward'
    integer, parameter :: expected_abort_code = 1  ! mNetwork fail-fast uses `error stop 1`
    integer, parameter :: no_abort_code = 9        ! Child sentinel when the abort did NOT fire

    character(len=1024) :: self_path  ! argv[0]: path to this executable, used to re-invoke
    character(len=1200) :: cmd        ! Command line that re-launches this program as the child
    integer :: exitstat               ! Exit status of the re-invoked child

    if (command_argument_count() >= 1) then
        ! ---- child mode: run the pass that must abort ----
        call run_empty_forward()
        print '(A, 1X, A)', 'CHILD', 'expected fail-fast abort did not occur'
        error stop no_abort_code
    end if

    ! ---- parent mode: re-invoke and inspect the child's exit status ----
    call get_command_argument(0, self_path)
    cmd = "'"//trim(self_path)//"' child"
    call execute_command_line(cmd, exitstat=exitstat)

    if (exitstat /= expected_abort_code) then
        print '(A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
            'forward on empty network did not abort with code 1 (child exit)', exitstat
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

contains

    subroutine run_empty_forward()
        !! Build an empty (zero-layer) network and forward a vector through it.
        type(Network) :: net        ! Network with zero layers
        type(DenseLayer) :: none(0) ! Zero-length layer list (empty network)
        real(real64), allocatable :: y(:)  ! Never assigned: forward must abort first

        call network_init(net, none)
        ! No layers exist, so any forward pass must trip the empty-network check.
        y = net%forward([1.0_real64])
    end subroutine run_empty_forward

end program testNetworkEmptyForward
