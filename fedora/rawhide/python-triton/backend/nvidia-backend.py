# SPDX-License-Identifier: MIT
"""Fedora smoke test (Source11): the nvidia backend must fail gracefully.

This triton build targets AMD GPUs: the 'amd' backend is the working one
(see default-backend.py). The 'nvidia' backend is still shipped in the
wheel, so this test verifies it is registered but refuses to activate on
this host: forcing TRITON_DEFAULT_BACKEND=nvidia must raise the clean
"not active" RuntimeError instead of crashing, segfaulting, or partially
working.

Skipped (not failed) on a host where the nvidia driver is genuinely
active (NVIDIA GPU + CUDA torch) -- that is not this package's target.
"""

import contextlib
import os

import pytest


@contextlib.contextmanager
def _force_nvidia_backend():
    old = os.environ.get("TRITON_DEFAULT_BACKEND")
    os.environ["TRITON_DEFAULT_BACKEND"] = "nvidia"
    try:
        yield
    finally:
        if old is None:
            os.environ.pop("TRITON_DEFAULT_BACKEND", None)
        else:
            os.environ["TRITON_DEFAULT_BACKEND"] = old


@pytest.fixture()
def force_nvidia_backend():
    with _force_nvidia_backend():
        yield


def _check():
    """Return 'ok', or 'skipped' on a host with an active nvidia driver."""
    from triton.backends import backends
    if backends["nvidia"].driver.is_active():
        return "skipped"
    import importlib
    # The triton.runtime package attribute 'driver' is the DriverConfig
    # *instance* (it shadows the submodule), so fetch the module itself.
    driver_mod = importlib.import_module("triton.runtime.driver")
    # _create_driver() is the exact selection path driver.active uses on
    # first access; calling it directly also bypasses the instance's
    # driver cache (a default driver may already be cached by other smoke
    # tests running earlier in the same session).
    try:
        driver_mod._create_driver()
    except RuntimeError as e:
        assert "Backend device 'nvidia' is not active" in str(e), e
        return "ok"
    raise AssertionError(
        "nvidia backend activated on a host without an active nvidia driver")


def test_nvidia_backend_registered():
    from triton.backends import backends
    assert "nvidia" in backends, sorted(backends)


def test_nvidia_backend_fails_gracefully(force_nvidia_backend):
    if _check() == "skipped":
        pytest.skip("nvidia driver active: not this package's target host")


if __name__ == "__main__":
    test_nvidia_backend_registered()
    with _force_nvidia_backend():
        print(_check())
    print("nvidia-backend smoke test OK")
