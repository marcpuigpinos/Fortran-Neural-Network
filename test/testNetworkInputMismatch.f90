! AI Generated
program testNetworkInputMismatch
    !! Verify `Network%forward` fails fast when the input length is wrong.
    !!
    !! Pushing a vector whose length differs from layer 1's `input_size` must
    !! abort the program with `mNetwork`'s fail-fast `error stop 1` rather than
    !! misbehave. Because that abort would kill the test harness, the check is
    !! run in a CHILD process: this program re-invokes itself with a `child`
    !! argument, the child performs the offending forward pass, and the parent
    !! asserts the child exited non-zero. The child that unexpectedly does NOT
    !! abort stops with a DISTINCT sentinel code (9), so the parent tells
    !! "aborted as required" (exit 1) apart from "failed to abort" (exit 9 or
    !! 0) or "child never launched" (e.g. 127) — only exit code 1 is a PASS.
    !! This self-reinvocation convention was adopted because the fpm/Makefile
    !! harness runs every `test*.f90` and requires exit 0, with no built-in
    !! notion of an expected-abort test.
    !! Prints `PASS testNetworkInputMismatch` on success; prints a
    !! `FAIL testNetworkInputMismatch ...` message and aborts with
    !! `error stop 1` when the child did not abort with code 1.

    use, intrinsic :: iso_fortran_env, only: real64
    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkInputMismatch'
    integer, parameter :: expected_abort_code = 1  ! mNetwork fail-fast uses `error stop 1`
    integer, parameter :: no_abort_code = 9        ! Child sentinel when the abort did NOT fire

    character(len=1024) :: self_path  ! argv[0]: path to this executable, used to re-invoke
    character(len=1200) :: cmd        ! Command line that re-launches this program as the child
    integer :: exitstat               ! Exit status of the re-invoked child

    if (command_argument_count() >= 1) then
        ! ---- child mode: run the pass that must abort ----
        call run_mismatched_forward()
        ! Reaching here means the library did not abort: report distinctly.
        print '(A, 1X, A)', 'CHILD', 'expected fail-fast abort did not occur'
        error stop no_abort_code
    end if

    ! ---- parent mode: re-invoke and inspect the child's exit status ----
    call get_command_argument(0, self_path)
    cmd = "'"//trim(self_path)//"' child"
    call execute_command_line(cmd, exitstat=exitstat)

    if (exitstat /= expected_abort_code) then
        print '(A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
            'mismatched-input forward did not abort with code 1 (child exit)', exitstat
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

contains

    subroutine run_mismatched_forward()
        !! Build a valid 2->3 network and feed it a length-3 vector (expects 2).
        type(Network) :: net        ! Single-layer network with input_size = 2
        type(DenseLayer) :: layers(1)  ! Caller stack holding one 2->3 dense layer
        real(real64), allocatable :: y(:)  ! Never assigned: forward must abort first

        call dense_init(layers(1), 2, 3)
        call network_init(net, layers)
        ! Layer 1 consumes 2 entries; supplying 3 must trip the input-size check.
        y = net%forward([1.0_real64, 2.0_real64, 3.0_real64])
    end subroutine run_mismatched_forward

end program testNetworkInputMismatch
