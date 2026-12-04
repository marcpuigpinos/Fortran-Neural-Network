! AI Generated
module mFortranNeuralNetwork
    !! Fortran Neural Network library.
    !!
    !! Provides the public API of the library. It exposes the library
    !! version, so that callers never depend on a hard-coded string, and the
    !! `Network` container with its `network_init` constructor: an ordered
    !! stack of layers able to evaluate a forward pass (backpropagation,
    !! loss functions and the training loop are later features). The version
    !! originates from the generated `mVersion` module, which the build
    !! derives from the VERSION file at the repo root, keeping a single
    !! source of truth.
    !!
    !! @author Fortran-Neural-Network project
    !! @version 0.5.0
    !! @license MIT

    ! The version constant is generated at build time from the VERSION
    ! file (see `mVersion`); no version literal lives in this source.
    use mVersion, only: library_version

    ! The network container is re-exported so that a consumer only ever
    ! `USE`s this module; the layer hierarchy stays internal behind it.
    use mNetwork, only: Network, network_init

    implicit none

    private

    public :: get_version
    public :: Network
    public :: network_init

contains

    pure function get_version() result(version)
        !! Return the current library version string.
        !!
        !! Provided so consumers can query the version at runtime without
        !! reading build metadata; pure and allocation-free beyond the
        !! result. The value is supplied by the generated version module.
        character(len=:), allocatable :: version  !! Current library version string

        version = library_version
    end function get_version

end module mFortranNeuralNetwork
