# SPDX-License-Identifier: BSD-3-Clause
"""Quantization (QAT flow) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/quantization suite (see test.sh).

  * test_quantization_imports - torch.quantization imports cleanly
  * test_qat_small            - prepare_qat + convert on a small model

"""


import torch

from torch import nn, quantization


def test_quantization_imports():
    import torch.quantization
    assert torch.quantization is not None


def test_qat_small():
    m = nn.Sequential(nn.Linear(4, 2), nn.ReLU())
    quantization.prepare_qat(m, inplace=True)
    for _ in range(2):
        m(torch.randn(8, 4))
    m.qconfig = None
    qc = quantization.convert(m)
    out = qc(torch.randn(2, 4))
    assert out.shape == (2, 2)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("quantization smoke test OK")
