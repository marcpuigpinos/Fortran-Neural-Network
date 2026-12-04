! AI Generated
program testNetworkForward
    !! Verify `Network` construction and its chained forward pass numerically.
    !!
    !! Builds a two-`DenseLayer` stack (2 -> 3 -> 1) from `network_init`, with
    !! weights and biases set directly, and pushes a fixed input through it.
    !! Layer 1 (n_in = 2, n_out = 3) uses rows of W = [1,0], [0,1], [1,1] and
    !! bias [1, 2, 3]; on x = [2, 5] its output is h = [3, 7, 10]. Layer 2
    !! (n_in = 3, n_out = 1) uses W = [2, -1, 0.5] and bias [1], so the final
    !! output is y = 2*3 + (-1)*7 + 0.5*10 + 1 = 5, checked against a
    !! hand-computed constant. A second, single-layer 2 -> 3 network proves the
    !! forward result length always equals the LAST layer's output size
    !! (1 for the 2->3->1 stack, 3 for the single 2->3 network). Any error in
    !! the layer chaining (wrong order, a layer fed the wrong vector) shows up
    !! here as a wrong value or a wrong result length.
    !! Prints `PASS testNetworkForward` on success; prints a
    !! `FAIL testNetworkForward ...` message and aborts with `error stop 1`
    !! on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkForward'
    real(real64), parameter :: tol = 1.0e-12_real64  ! Absolute tolerance for element comparisons

    type(DenseLayer) :: layers(2)      ! Caller layer stack: [2->3, 3->1], fed to network_init
    type(Network) :: net               ! Network built as an owning deep copy of layers
    real(real64) :: x(2)               ! Fixed network input vector [2, 5]
    real(real64) :: expect(1)          ! Hand-computed expected output for the 2->3->1 stack
    real(real64), allocatable :: y(:)  ! Result of net%forward(x)

    type(DenseLayer) :: single(1)      ! Single-layer stack: one 2->3 dense layer
    type(Network) :: net_single        ! Single-layer network (length-of-result check)
    real(real64), allocatable :: y_single(:)  ! Result of net_single%forward(x)

    x = [2.0_real64, 5.0_real64]
    expect = [5.0_real64]

    ! --- Two-layer 2 -> 3 -> 1 stack -------------------------------------
    call dense_init(layers(1), 2, 3)
    call dense_init(layers(2), 3, 1)
    layers(1)%weights(1, :) = [1.0_real64, 0.0_real64]
    layers(1)%weights(2, :) = [0.0_real64, 1.0_real64]
    layers(1)%weights(3, :) = [1.0_real64, 1.0_real64]
    layers(1)%bias = [1.0_real64, 2.0_real64, 3.0_real64]
    layers(2)%weights(1, :) = [2.0_real64, -1.0_real64, 0.5_real64]
    layers(2)%bias = [1.0_real64]

    call network_init(net, layers)
    y = net%forward(x)

    ! The result length must equal the LAST layer's output size (n_out = 1).
    if (.not. allocated(y)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward returned an unallocated vector'
        error stop 1
    end if
    if (size(y) /= 1) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward result length does not equal last layer output size (1)'
        error stop 1
    end if

    ! Chained value must match the hand-computed 2*3 + (-1)*7 + 0.5*10 + 1 = 5.
    if (any(abs(y - expect) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'chained forward result does not match the hand-computed value'
        error stop 1
    end if

    ! --- Single-layer 2 -> 3 network: result length equals that layer ------
    call dense_init(single(1), 2, 3)
    call network_init(net_single, single)
    y_single = net_single%forward(x)
    if (.not. allocated(y_single)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'single-layer forward returned an unallocated vector'
        error stop 1
    end if
    if (size(y_single) /= 3) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'single-layer forward result length does not equal output size (3)'
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testNetworkForward
