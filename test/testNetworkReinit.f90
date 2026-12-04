! AI Generated
program testNetworkReinit
    !! Verify repeated `network_init` on the same variable is safe.
    !!
    !! `network_init` releases any previous stack before copying, so it may be
    !! called several times on one `Network`, including with a DIFFERENT number
    !! of layers. This drives the same variable through 2 layers (2 -> 3 -> 1,
    !! parameter count 13), then a SHRINK to 1 layer (2 -> 3, count 9), then a
    !! GROW back to 2 layers (count 13) again, asserting after each call that
    !! `parameter_count` matches the new topology and that a forward pass still
    !! returns the expected result length. Under `-fcheck=all` a re-initialiser
    !! that failed to release prior storage would abort here, so this also
    !! guards against the double-allocation bug the `dense_init` idempotency
    !! pattern was written to avoid.
    !! Prints `PASS testNetworkReinit` on success; prints a
    !! `FAIL testNetworkReinit ...` message and aborts with `error stop 1`
    !! on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkReinit'
    integer, parameter :: pc_two = (3 * 2 + 3) + (1 * 3 + 1)  ! 2->3 and 3->1 dense stack total (13)
    integer, parameter :: pc_one = (3 * 2 + 3)                ! single 2->3 dense layer total (9)

    type(Network) :: net          ! Network re-initialised several times in place
    type(DenseLayer) :: two(2)    ! Two-layer stack fixture: [2->3, 3->1]
    type(DenseLayer) :: one(1)    ! One-layer stack fixture: [2->3]
    real(real64) :: x(2)          ! Fixed input valid for every topology (all start at n_in = 2)
    real(real64), allocatable :: y(:)  ! Forward result after a re-initialisation

    call dense_init(two(1), 2, 3)
    call dense_init(two(2), 3, 1)
    call dense_init(one(1), 2, 3)
    x = [1.0_real64, 1.0_real64]

    ! First init: two layers -> 13 parameters.
    call network_init(net, two)
    if (net%parameter_count() /= pc_two) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'first network_init parameter_count is not 13'
        error stop 1
    end if

    ! Re-init with FEWER layers (shrink 2 -> 1): must release the old stack
    ! and adopt the new topology (9 parameters, forward length 3).
    call network_init(net, one)
    if (net%parameter_count() /= pc_one) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'shrinking network_init parameter_count is not 9'
        error stop 1
    end if
    y = net%forward(x)
    if (size(y) /= 3) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward after shrink does not return a length-3 vector'
        error stop 1
    end if

    ! Re-init again back to two layers (grow): count returns to 13 and the
    ! forward runs end-to-end producing the last layer's length (1).
    call network_init(net, two)
    if (net%parameter_count() /= pc_two) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'growing network_init parameter_count is not 13'
        error stop 1
    end if
    y = net%forward(x)
    if (size(y) /= 1) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward after grow does not return a length-1 vector'
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testNetworkReinit
