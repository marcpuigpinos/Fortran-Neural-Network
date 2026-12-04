! AI Generated
program testNetworkOwnership
    !! Verify `network_init` deep-copies (owns) the caller's layers.
    !!
    !! Builds a 2 -> 3 -> 1 network from a caller-owned layer array, records
    !! the forward result and `parameter_count`, then mutates the CALLER's
    !! layer objects (overwrites every weight and bias with a large constant)
    !! and re-evaluates. Because `network_init` copies each layer into storage
    !! the network owns, the network's forward result and parameter count must
    !! be identical after the caller's objects were changed — proving there is
    !! no aliasing between a network and the temporaries it was built from. A
    !! sanity check confirms the caller's array really did change, so the test
    !! cannot pass by accident on an unchanged fixture.
    !! Prints `PASS testNetworkOwnership` on success; prints a
    !! `FAIL testNetworkOwnership ...` message and aborts with `error stop 1`
    !! on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mFortranNeuralNetwork, only: Network, network_init
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testNetworkOwnership'
    real(real64), parameter :: tol = 1.0e-12_real64  ! Absolute tolerance for element comparisons
    real(real64), parameter :: poison = 999.0_real64  ! Value written to mutate the caller layers

    type(DenseLayer) :: layers(2)      ! Caller layer stack: [2->3, 3->1], mutated after init
    type(Network) :: net               ! Network built as an owning deep copy of layers
    real(real64) :: x(2)               ! Fixed network input vector
    real(real64), allocatable :: y0(:) ! Forward result captured BEFORE caller mutation
    real(real64), allocatable :: y1(:) ! Forward result captured AFTER caller mutation
    integer :: pc0                     ! parameter_count captured BEFORE caller mutation
    integer :: pc1                     ! parameter_count captured AFTER caller mutation

    x = [1.0_real64, 2.0_real64]

    call dense_init(layers(1), 2, 3)
    call dense_init(layers(2), 3, 1)
    layers(1)%weights(1, :) = [1.0_real64, 2.0_real64]
    layers(1)%weights(2, :) = [3.0_real64, 4.0_real64]
    layers(1)%weights(3, :) = [5.0_real64, 6.0_real64]
    layers(1)%bias = [0.5_real64, 1.5_real64, 2.5_real64]
    layers(2)%weights(1, :) = [1.0_real64, 0.0_real64, -1.0_real64]
    layers(2)%bias = [7.0_real64]

    call network_init(net, layers)
    y0 = net%forward(x)
    pc0 = net%parameter_count()

    ! Mutate the caller's own layer objects: if the network aliased them, its
    ! answers would change; because it deep-copies, they must stay identical.
    layers(1)%weights = poison
    layers(1)%bias = poison
    layers(2)%weights = poison
    layers(2)%bias = poison

    ! Sanity: confirm the caller's array really changed (so a "no aliasing"
    ! result cannot be an artefact of an un-mutated fixture).
    if (layers(1)%weights(1, 1) /= poison) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'caller layer was not mutated, ownership check is vacuous'
        error stop 1
    end if

    y1 = net%forward(x)
    pc1 = net%parameter_count()

    ! The network's forward output must be unchanged by caller mutation.
    if (allocated(y0) .neqv. allocated(y1)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward allocation state changed after caller mutation'
        error stop 1
    end if
    if (size(y0) /= size(y1)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward result length changed after caller mutation'
        error stop 1
    end if
    if (any(abs(y0 - y1) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward values changed after caller mutation (network aliases caller)'
        error stop 1
    end if

    ! The parameter count must be unchanged too.
    if (pc0 /= pc1) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'parameter_count changed after caller mutation'
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testNetworkOwnership
