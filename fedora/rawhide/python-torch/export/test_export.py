# SPDX-License-Identifier: BSD-3-Clause
"""torch.export smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/export suite (see test.sh).

  * test_export_small_model - export a small Linear, run the exported module

"""


import torch

from torch import nn
from torch.export import export


def test_export_small_model():
    m = nn.Linear(4, 2)
    ex = export(m, (torch.randn(2, 4),))
    out = ex.module()(torch.randn(2, 4))
    assert out.shape == (2, 2)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("export smoke test OK")
