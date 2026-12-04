! AI Generated
program testNetworkLayerMismatch
    !! Verify `Network%forward` fails fast on a consecutive-layer mismatch.
    !!
    !! A stack whose layer *i* produces a different width than layer *i+1*
    !! consumes must be rejected before any arithmetic. Here layer 1 is 2 -> 3
    !! (output width 3) and layer 2 is 4 -> 1 (input width 4): the input vector
    !! matches layer 1 (length 2), so the failure must come from the pairwise
    !! output-vs-input check, which aborts via `mNetwork`'s `error stop 1`.
    !! The abort would kill the harness, so the offending pass runs in a CHILD
    !! process that this program re-invokes with a `child` argument; the parent
    !! asserts the child exited with code 1. A child that unexpectedly does not
    !! abort stops with a distinct sentinel (9), keeping "aborted correctly"
    !! apart from "failed to abort" or "child never launched". This
    !! self-reinvocation convention exists because the fpm/Makefile harness
    !! requires every `test*.f90` to exit 0 and has no expected-abort support.
    !! Prints `PASS testNetworkLayerMismatch` on success; prints a
    !! `FAIL testNetworkLayerMismatch ...` message and aborts with
    !! `error stop 1` when the child did not abort with code 1.

    use, intrinsic :: iso_fortran_env, only: real64
    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkLayerMismatch'
    integer, parameter :: expected_abort_code = 1  ! mNetwork fail-fast uses `error stop 1`
    integer, parameter :: no_abort_code = 9        ! Child sentinel when the abort did NOT fire

    character(len=1024) :: self_path  ! argv[0]: path to this executable, used to re-invoke
    character(len=1200) :: cmd        ! Command line that re-launches this program as the child
    integer :: exitstat               ! Exit status of the re-invoked child

    if (command_argument_count() >= 1) then
        ! ---- child mode: run the pass that must abort ----
        call run_mismatched_forward()
        print '(A, 1X, A)', 'CHILD', 'expected fail-fast abort did not occur'
        error stop no_abort_code
    end if

    ! ---- parent mode: re-invoke and inspect the child's exit status ----
    call get_command_argument(0, self_path)
    cmd = "'"//trim(self_path)//"' child"
    call execute_command_line(cmd, exitstat=exitstat)

    if (exitstat /= expected_abort_code) then
        print '(A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
            'consecutive-layer mismatch did not abort with code 1 (child exit)', exitstat
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

contains

    subroutine run_mismatched_forward()
        !! Build a 2->3 then 4->1 stack and forward a length-2 vector through it.
        type(Network) :: net        ! Two-layer network whose widths disagree
        type(DenseLayer) :: layers(2)  ! Caller stack: [2->3, 4->1]
        real(real64), allocatable :: y(:)  ! Never assigned: forward must abort first

        call dense_init(layers(1), 2, 3)
        call dense_init(layers(2), 4, 1)
        call network_init(net, layers)
        ! Input length 2 matches layer 1, but layer 1 emits 3 while layer 2
        ! consumes 4, so the consecutive-pair check must abort.
        y = net%forward([1.0_real64, 2.0_real64])
    end subroutine run_mismatched_forward

end program testNetworkLayerMismatch
