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
    from cupyx import jit  # cupy.jit is not top-level in 14.1.1
    @jit()
    def double(x):
        return x * 2

    x = double(cupy.arange(8, dtype="float32"))
    assert float(x[-1]) == 14.0
    print("SMOKE OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
