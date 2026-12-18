# SPDX-License-Identifier: MIT
"""Fedora smoke test (Source12): the amd backend on real AMD GPUs.

Positive hardware tests, gated on a live AMD GPU detected via amdsmi (the
AMD system management interface). In a CPU-only build environment -- no
GPU, and usually no amdsmi either -- every test here skips; the
hardware-independent parts of the backend contract are covered by
default-backend.py and nvidia-backend.py.

On an AMD GPU host (with the ROCm torch this build targets) these tests
verify:
  * the amd backend reports itself active,
  * with no TRITON_DEFAULT_BACKEND the auto-selected default driver is
    the amd driver, and
  * a small triton kernel launches through that default driver and the
    result is correct.
"""

import os

import pytest


def has_amd_gpu() -> bool:
    """Return True if amdsmi is importable and reports at least one GPU."""
    try:
        import amdsmi
    except ImportError:
        # amdsmi not installed: not a ROCm host environment
        return False
    try:
        amdsmi.amdsmi_init()
    except (amdsmi.AmdSmiException, OSError):
        # Driver not loaded, no AMD GPU present, or missing system libraries
        return False

    try:
        gpus = amdsmi.amdsmi_get_processor_handles()
        return len(gpus) > 0
    except amdsmi.AmdSmiException:
        return False
    finally:
        try:
            amdsmi.amdsmi_shut_down()
        except amdsmi.AmdSmiException:
            pass


@pytest.fixture(autouse=True)
def _require_amd_gpu():
    if not has_amd_gpu():
        pytest.skip("no live AMD GPU (amdsmi): amd-backend checks need hardware")
    # Force the default (auto-detect) path: no backend forced via env
    os.environ.pop("TRITON_DEFAULT_BACKEND", None)
    yield


def test_amd_backend_active():
    from triton.backends import backends
    assert backends["amd"].driver.is_active()


def test_default_driver_is_amd():
    from triton.backends import backends
    from triton.runtime import driver
    # The auto-selected default driver must be exactly the amd driver
    assert type(driver.active) is backends["amd"].driver


def test_kernel_launches_through_default_driver():
    import torch
    import triton
    import triton.language as tl

    @triton.jit
    def _smoke_kernel(X, Y, BLOCK: tl.constexpr):
        offs = tl.program_id(0) * BLOCK + tl.arange(0, BLOCK)
        tl.store(Y + offs, tl.load(X + offs) + 1.0)

    n = 1024
    # ROCm torch exposes the GPU under the 'cuda' device name
    x = torch.arange(n, device="cuda", dtype=torch.float32)
    y = torch.empty_like(x)
    _smoke_kernel[(n // 256,)](x, y, BLOCK=256)
    torch.cuda.synchronize()
    assert torch.equal(y, x + 1.0)


if __name__ == "__main__":
    if not has_amd_gpu():
        print("no live AMD GPU (amdsmi): amd-backend checks skipped")
        raise SystemExit(0)
    os.environ.pop("TRITON_DEFAULT_BACKEND", None)
    test_amd_backend_active()
    test_default_driver_is_amd()
    test_kernel_launches_through_default_driver()
    print("amd-backend smoke test OK")
