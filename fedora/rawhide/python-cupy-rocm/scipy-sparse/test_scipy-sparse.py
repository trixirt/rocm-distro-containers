import sys

import cupy


def main() -> int:
    print("cupy", cupy.__version__, "| is_hip:", cupy.cuda.runtime.is_hip)
    # NOTE: no device NAME here -- cupy 14.x has no cupy.cuda.get_device_name
    # (and no Device.name property); the name is already in the rocminfo
    # section of /test.log. Keep the smoke API surface version-stable so it
    # runs against both the rawhide cupy and test-RPM overrides.
    dev = cupy.cuda.Device()
    print("device", dev.id)
    from cupyx.scipy.sparse import csr_matrix
    s = csr_matrix(cupy.eye(8, dtype="float32"))
    v = s @ cupy.ones((8, 1), dtype="float32")
    assert tuple(v.shape) == (8, 1)
    print("SMOKE OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
