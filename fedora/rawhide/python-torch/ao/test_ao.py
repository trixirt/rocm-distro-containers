# SPDX-License-Identifier: BSD-3-Clause
"""AO (pytorch/ao sparsity+quantization) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/ao suite (see test.sh).

  * test_ao_imports - torch.ao + sparsity/quantization import cleanly
  * test_ao_substrate - small Linear forward/backward (the suite's substrate)

"""


import torch

from torch import nn


def test_ao_imports():
    import torch.ao
    import torch.ao.quantization
    assert torch.ao is not None


def test_ao_substrate():
    m = nn.Linear(8, 4)
    x = torch.randn(4, 8)
    out = m(x)
    assert out.shape == (4, 4)
    out.sum().backward()
    assert all(p.grad is not None for p in m.parameters())


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("ao smoke test OK")
