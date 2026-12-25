# SPDX-License-Identifier: BSD-3-Clause
"""Autograd smoke test: the backprop engine.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe, and on a ROCm host additionally verifies on
the GPU. Will be copied back into the python-torch package as a SourceNN
smoke test run from %check. In the docker lane these smoke tests GATE the
full run of the upstream test/autograd suite (see test.sh).

  * test_autograd_imports - torch.autograd + custom Function import cleanly
  * test_backward_cpu     - gradcheck on a small op + analytic grad check
                            (d(sum(x^2))/dx == 2x) on CPU
  * test_backward_gpu     - same analytic check on the 'cuda' device
                            (skip without a GPU; no gradcheck there --
                            FP64 is slow on this APU)
"""

import torch


def test_autograd_imports():
    import torch.autograd
    assert torch.autograd.Function is not None
    assert torch.autograd.gradcheck is not None


def test_backward_cpu():
    x = torch.randn(4, 4, dtype=torch.float64, requires_grad=True)
    assert torch.autograd.gradcheck(lambda t: (t ** 2).sum(), (x,))
    y = (x ** 2).sum()
    y.backward()
    assert torch.allclose(x.grad, 2 * x.detach())


def test_backward_gpu():
    if not torch.cuda.is_available():
        # lazy import: this file also runs standalone (python test_autograd.py)
        # in containers where pytest is not installed
        import pytest
        pytest.skip("no GPU: torch.cuda.is_available() is False")
    x = torch.randn(4, 4, device="cuda", requires_grad=True)
    (x ** 2).sum().backward()
    torch.cuda.synchronize()
    assert torch.allclose(x.grad.cpu(), 2 * x.detach().cpu(), rtol=1e-4, atol=1e-5)


if __name__ == "__main__":
    test_autograd_imports()
    test_backward_cpu()
    if torch.cuda.is_available():
        test_backward_gpu()
        print("gpu backward test OK")
    else:
        print("gpu backward test skipped (no GPU)")
    print("autograd smoke test OK")
