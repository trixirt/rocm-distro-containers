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
    import cupyx.profiler
    # profile() takes no args in 14.1.1 and 14.3
    with cupyx.profiler.profile():
        x = cupy.arange(16, dtype="float32")
        x + 1
    print("SMOKE OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
