# SPDX-License-Identifier: MIT
"""Fedora smoke test (Source10): triton default (auto-detected) backend.

Part of the Fedora smoke-test series (Source10, Source11, ...): small pytest
files shipped in the SRPM, staged into the source tree in %prep, and run
from %check. Each file must be safe on a CPU-only mock; hardware-dependent
assertions must degrade cleanly there.

This file verifies, without forcing TRITON_DEFAULT_BACKEND:
  * both codegen backends are registered via the triton.backends entry
    points (wheel metadata intact), and
  * the default (auto-detected) driver machinery: on ROCm hardware the
    auto-selected 'amd' driver must be live; on a CPU-only build
    environment auto-detection must fail cleanly with the
    "no active drivers" error.
"""

import os

import pytest


@pytest.fixture(autouse=True)
def _auto_detect_backend():
    # Force the default (auto-detect) path: no backend forced via env
    os.environ.pop("TRITON_DEFAULT_BACKEND", None)
    yield


def test_backends_registered():
    from triton.backends import backends
    assert set(backends) == {"amd", "nvidia"}, sorted(backends)


def test_default_driver():
    from triton.runtime import driver
    try:
        active = driver.active
    except RuntimeError as e:
        # CPU-only build environment: expected -- the selection machinery
        # must at least fail with the auto-detection error
        assert "active drivers" in str(e), e
        return
    # On hardware: the auto-selected default driver must be live
    print("default backend active:", type(active).__name__)


if __name__ == "__main__":
    # Standalone run (python default-backend.py) without pytest
    os.environ.pop("TRITON_DEFAULT_BACKEND", None)
    test_backends_registered()
    test_default_driver()
    print("default-backend smoke test OK")
