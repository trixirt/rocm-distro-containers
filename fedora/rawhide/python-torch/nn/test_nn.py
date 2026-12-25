# SPDX-License-Identifier: BSD-3-Clause
"""NN smoke test: torch.nn (neural network modules).

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe, and on a ROCm host additionally verifies on
the GPU. Will be copied back into the python-torch package as a SourceNN
smoke test run from %check. In the docker lane these smoke tests GATE the
full run of the upstream test/nn suite (see test.sh).

  * test_nn_imports - torch.nn + functional import cleanly
  * test_mlp_cpu    - small MLP (Linear-ReLU-Linear) forward + backward
                      on CPU: shapes, finiteness, gradients flow
  * test_mlp_gpu    - same weights on the 'cuda' device (ROCm), output
                      matches the CPU reference (skip without a GPU)
"""

import torch

from torch import nn


class _MLP(nn.Module):
    def __init__(self):
        super().__init__()
        self.net = nn.Sequential(nn.Linear(16, 32), nn.ReLU(), nn.Linear(32, 4))

    def forward(self, x):
        return self.net(x)


def test_nn_imports():
    import torch.nn
    import torch.nn.functional as F
    assert nn.Linear is not None
    assert F.relu is not None


def test_mlp_cpu():
    m = _MLP()
    x = torch.randn(8, 16)
    out = m(x)
    assert out.shape == (8, 4)
    assert torch.isfinite(out).all()
    out.sum().backward()
    grads = [p.grad for p in m.parameters() if p.grad is not None]
    assert len(grads) == 4
    assert all(torch.isfinite(g).all() and g.abs().sum() > 0 for g in grads)


def test_mlp_gpu():
    if not torch.cuda.is_available():
        # lazy import: this file also runs standalone (python test_nn.py)
        # in containers where pytest is not installed
        import pytest
        pytest.skip("no GPU: torch.cuda.is_available() is False")
    m = _MLP()
    x = torch.randn(8, 16)
    # nn.Module.to() moves IN PLACE and returns self, so m must still be on
    # CPU when we take the reference; moving first (as before) left m on cuda
    # and made the CPU forward a device-mismatch RuntimeError.
    out_cpu = m(x)
    m.to("cuda")  # same module, now on the device (same weights)
    out_gpu = m(x.to("cuda"))
    torch.cuda.synchronize()
    torch.testing.assert_close(out_gpu.cpu(), out_cpu, rtol=1e-3, atol=1e-4)
    out_gpu.sum().backward()
    torch.cuda.synchronize()


if __name__ == "__main__":
    test_nn_imports()
    test_mlp_cpu()
    if torch.cuda.is_available():
        test_mlp_gpu()
        print("gpu mlp test OK")
    else:
        print("gpu mlp test skipped (no GPU)")
    print("nn smoke test OK")
