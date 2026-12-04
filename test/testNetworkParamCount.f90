! AI Generated
program testNetworkParamCount
    !! Verify `Network%parameter_count` sums parameters across all layers.
    !!
    !! Builds a 2 -> 3 dense layer followed by a 3 -> 1 dense layer, whose
    !! per-layer counts are `n_out*n_in + n_out` = (3*2+3) = 9 and (1*3+1) = 4,
    !! so the network total is 9 + 4 = 13. Note: the feature brief quotes this
    !! total as 16, but `(2*3+3) + (3*1+1)` = 6+3 + 3+1 = 13 — the brief's 16
    !! is an arithmetic slip; the test asserts the arithmetically correct 13
    !! (derived from named per-layer terms, not a bare literal). It then shows
    !! an empty layer list (zero layers) yields a count of 0, confirming the
    !! sum over an empty stack contributes nothing.
    !! Prints `PASS testNetworkParamCount` on success; prints a
    !! `FAIL testNetworkParamCount ...` message and aborts with `error stop 1`
    !! on any mismatch.

    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkParamCount'
    integer, parameter :: first_layer = 3 * 2 + 3    ! 2->3 dense layer: n_out*n_in + n_out (9)
    integer, parameter :: second_layer = 1 * 3 + 1   ! 3->1 dense layer: n_out*n_in + n_out (4)
    integer, parameter :: expect_total = first_layer + second_layer  ! Stack total (13)

    type(DenseLayer) :: layers(2)  ! Two-layer stack: [2->3, 3->1]
    type(DenseLayer) :: none(0)    ! Zero-length layer list (empty network)
    type(Network) :: net           ! Network under test, reused for both cases

    call dense_init(layers(1), 2, 3)
    call dense_init(layers(2), 3, 1)

    ! 2 -> 3 and 3 -> 1 dense stack must total 13 trainable parameters.
    call network_init(net, layers)
    if (net%parameter_count() /= expect_total) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'parameter_count of 2->3 + 3->1 stack is not 13'
        error stop 1
    end if

    ! An empty layer list yields an empty network with zero parameters.
    call network_init(net, none)
    if (net%parameter_count() /= 0) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'parameter_count of a zero-layer network is not 0'
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testNetworkParamCount
