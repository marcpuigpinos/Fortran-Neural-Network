! AI Generated
program testDenseLayerInitActivation
    !! Verify the optional activation argument of `dense_init`.
    !!
    !! The fourth dummy of `dense_init` is `class(Activation), optional`, and
    !! the owned component `activation` decides whether a layer is affine or
    !! activated. This test pins all of the ownership behaviour:
    !!
    !! * `dense_init(layer, n_in, n_out)` (3 arguments, pre-existing callers)
    !!   leaves `activation` unallocated and the forward pass affine.
    !! * `dense_init(layer, n_in, n_out, act)` allocates the component and the
    !!   forward pass applies the activation, checked against hand-computed
    !!   sigmoid values (z = [0, 1] -> [0.5, 0.7310585786300049]) and against
    !!   ReLU (z = [-1, 2] -> [0, 2]), which also proves the DYNAMIC type
    !!   survives the `source=` deep copy.
    !! * Re-initialising WITHOUT `act` clears a previously attached activation
    !!   (component deallocated and the forward output back to affine).
    !! * Re-initialising WITH the layer's own component (`source=` aliasing
    !!   guard in `dense_init`) keeps the activation attached.
    !!
    !! Prints `PASS testDenseLayerInitActivation` on success; prints a
    !! `FAIL testDenseLayerInitActivation ...` message and aborts with
    !! `error stop 1` on any mismatch.

    use, intrinsic :: iso_fortran_env, only: real64
    use mActivations, only: ReLU, Sigmoid
    use mDenseLayer, only: DenseLayer, dense_init

    implicit none

    ! Test name reused in every PASS/FAIL message so failures identify the suite entry.
    character(len=*), parameter :: test_name = 'testDenseLayerInitActivation'
    real(real64), parameter :: tol = 1.0e-12_real64  ! Absolute tolerance for the activated outputs

    integer, parameter :: n_in = 1   ! Single input: z is then driven by one weight
    integer, parameter :: n_out = 2  ! Two pre-activation values

    type(DenseLayer) :: layer   ! Layer whose activation ownership is under test
    type(Sigmoid) :: sig        ! Activation passed to dense_init (deep-copied)
    ! `relu_act` cannot be called `relu`: a variable may not share its type's name.
    type(ReLU) :: relu_act      ! Second activation kind under test
    real(real64) :: y(n_out)    ! Forward output (fixed length: n_out is known here)
    real(real64), allocatable :: y_dyn(:)  ! Forward output received through the API

    ! ---- 1. three-argument init: no activation, affine forward ----
    call dense_init(layer, n_in, n_out)
    if (allocated(layer%activation)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'dense_init without act left the activation component allocated'
        error stop 1
    end if

    layer%weights(:, 1) = [1.0_real64, 1.0_real64]
    layer%bias = [-1.0_real64, 0.0_real64]

    y_dyn = layer%forward([1.0_real64])
    ! z = W*x + b = [1, 1] + [-1, 0] = [0, 1]: no activation, so y is z itself.
    if (any(abs(y_dyn - [0.0_real64, 1.0_real64]) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward of an activation-free layer is not the affine W*x + b'
        error stop 1
    end if

    ! ---- 2. init with an owned Sigmoid: activated forward ----
    call dense_init(layer, n_in, n_out, sig)
    if (.not. allocated(layer%activation)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'dense_init with act did not allocate the activation component'
        error stop 1
    end if

    layer%weights(:, 1) = [1.0_real64, 1.0_real64]
    layer%bias = [-1.0_real64, 0.0_real64]
    y_dyn = layer%forward([1.0_real64])
    ! z = [0, 1] -> sigmoid = [0.5, 1/(1 + exp(-1))].
    y = [0.5_real64, 1.0_real64 / (1.0_real64 + exp(-1.0_real64))]
    if (any(abs(y_dyn - y) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward with an owned Sigmoid does not apply the sigmoid'
        error stop 1
    end if

    ! The affine reference must differ from the activated one, otherwise the
    ! check above could pass on an identity activation.
    if (all(abs(y_dyn - [0.0_real64, 1.0_real64]) <= tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward with an owned activation still equals the affine output'
        error stop 1
    end if

    ! ---- 3. dynamic type preserved: an owned ReLU stays a ReLU ----
    call dense_init(layer, n_in, n_out, relu_act)
    if (.not. allocated(layer%activation)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'dense_init with a ReLU did not allocate the activation component'
        error stop 1
    end if
    layer%weights(:, 1) = [1.0_real64, 1.0_real64]
    layer%bias = [-1.0_real64, 0.0_real64]
    y_dyn = layer%forward([1.0_real64])
    ! z = [0, 1] under ReLU is [0, 1]; a sigmoid here would give [0.5, 0.731].
    y = [0.0_real64, 1.0_real64]
    if (any(abs(y_dyn - y) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'the owned activation lost its dynamic type (expected ReLU behaviour)'
        error stop 1
    end if
    ! Negative pre-activations clamp to zero under ReLU.
    layer%bias = [-1.0_real64, -2.0_real64]
    y_dyn = layer%forward([1.0_real64])
    if (any(abs(y_dyn) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'ReLU did not clamp negative pre-activations to zero'
        error stop 1
    end if

    ! ---- 4. re-init without act clears a previously attached activation ----
    call dense_init(layer, n_in, n_out, sig)
    if (.not. allocated(layer%activation)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'activation was not attached before the re-init that clears it'
        error stop 1
    end if
    call dense_init(layer, n_in, n_out)
    if (allocated(layer%activation)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            're-init without act kept the previously attached activation'
        error stop 1
    end if
    layer%weights(:, 1) = [1.0_real64, 1.0_real64]
    layer%bias = [-1.0_real64, 0.0_real64]
    y_dyn = layer%forward([1.0_real64])
    ! z = W*x + b = [1, 1] + [-1, 0] = [0, 1]: no activation, so y is z itself.
    if (any(abs(y_dyn - [0.0_real64, 1.0_real64]) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward after a clearing re-init is not the affine output'
        error stop 1
    end if

    ! ---- 5. re-init passing the owned component keeps it (aliasing guard) ----
    call dense_init(layer, n_in, n_out, sig)
    ! `layer%activation` is released inside dense_init; passing it back as the
    ! source must not lose the activation (the implementation deep-copies it
    ! before deallocating).
    call dense_init(layer, n_in, n_out, layer%activation)
    if (.not. allocated(layer%activation)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            're-init with the owned component as source lost the activation'
        error stop 1
    end if
    layer%weights(:, 1) = [1.0_real64, 1.0_real64]
    layer%bias = [-1.0_real64, 0.0_real64]
    y_dyn = layer%forward([1.0_real64])
    y = [0.5_real64, 1.0_real64 / (1.0_real64 + exp(-1.0_real64))]
    if (any(abs(y_dyn - y) > tol)) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'forward after a keeping re-init does not apply the sigmoid'
        error stop 1
    end if

    ! Dimensions survive every re-init above.
    if (layer%n_in /= n_in .or. layer%n_out /= n_out) then
        print '(A, 1X, A, 1X, A)', 'FAIL', test_name, &
            'dense_init re-initialisation changed the recorded dimensions'
        error stop 1
    end if

    print '(A, 1X, A)', 'PASS', test_name

end program testDenseLayerInitActivation