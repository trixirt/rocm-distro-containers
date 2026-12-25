# SPDX-License-Identifier: BSD-3-Clause
"""Mobile (CPU-side mobile/quantization passes) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/mobile suite (see test.sh).

  * test_quantize_dynamic_small - dynamic quant of a small Linear (CPU; the mobile suite is CPU-side)

"""


import torch

from torch import nn, quantization


def test_quantize_dynamic_small():
    m = nn.Linear(4, 2).eval()
    qm = quantization.quantize_dynamic(m, {nn.Linear}, dtype=torch.quint8)
    out = qm(torch.randn(2, 4))
    assert out.shape == (2, 2)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("mobile smoke test OK")
