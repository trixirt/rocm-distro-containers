# SPDX-License-Identifier: BSD-3-Clause
"""Inductor smoke test: the torch.compile codegen backend.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe, and on a ROCm host additionally verifies on
the GPU. Will be copied back into the python-torch package as a SourceNN
smoke test run from %check. In the docker lane these smoke tests GATE the
full run of the upstream test/inductor suite (see test.sh).

  * test_inductor_imports - torch._inductor + config import cleanly
  * test_compile_cpu      - torch.compile (inductor) on CPU matches eager
                            (exercises the CPU C++ codegen path)
  * test_compile_gpu      - torch.compile on the 'cuda' device (ROCm)
                            matches eager (inductor -> Triton codegen;
                            skip without a GPU)

Note: on rawhide's torch 2.14.1 these are blocked by the Python 3.15+
torch.compile guard until a fixed torch is in the repo.
"""

import torch


def _fn(x, w):
    return torch.relu(x @ w)


def test_inductor_imports():
    import torch._inductor
    import torch._inductor.config
    assert torch._inductor.config is not None


def test_compile_cpu():
    torch._dynamo.reset()
    x = torch.randn(16, 16)
    w = torch.randn(16, 16)
    ref = _fn(x, w)
    out = torch.compile(_fn)(x, w)
    torch.testing.assert_close(out, ref)


def test_compile_gpu():
    if not torch.cuda.is_available():
        # lazy import: this file also runs standalone (python test_inductor.py)
        # in containers where pytest is not installed
        import pytest
        pytest.skip("no GPU: torch.cuda.is_available() is False")
    torch._dynamo.reset()
    x = torch.randn(16, 16, device="cuda")
    w = torch.randn(16, 16, device="cuda")
    ref = _fn(x, w)
    out = torch.compile(_fn)(x, w)
    torch.cuda.synchronize()
    torch.testing.assert_close(out.cpu(), ref.cpu(), rtol=1e-3, atol=1e-4)


if __name__ == "__main__":
    test_inductor_imports()
    test_compile_cpu()
    if torch.cuda.is_available():
        test_compile_gpu()
        print("gpu compile test OK")
    else:
        print("gpu compile test skipped (no GPU)")
    print("inductor smoke test OK")
