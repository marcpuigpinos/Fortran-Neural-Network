! AI Generated
program testNetworkUninitParamCount
    !! Verify an uninitialized `Network` reports zero parameters.
    !!
    !! A freshly declared `Network` holds no layer storage at all (its private
    !! `items` array is unallocated). `parameter_count` must answer 0 for such
    !! a network rather than abort or read unallocated memory, so a driver can
    !! safely query a not-yet-built network. This is the zero-storage sibling
    !! of the empty-list case in `testNetworkParamCount`.
    !! Prints `PASS testNetworkUninitParamCount` on success; prints a
    !! `FAIL testNetworkUninitParamCount ...` message and aborts with
    !! `error stop 1` on a non-zero answer.

    use mFortranNeuralNetwork, only: Network

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkUninitParamCount'

    type(Network) :: net   ! Never initialised: holds no layer storage
    integer :: n           ! parameter_count answer for the uninitialized network

    n = net%parameter_count()
    if (n /= 0) then
        print '(A, 1X, A, 1X, A, 1X, I0)', 'FAIL', test_name, &
            'uninitialized network parameter_count is not 0 but', n
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testNetworkUninitParamCount
