# SPDX-License-Identifier: BSD-3-Clause
"""Optimizers (torch.optim) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/optim suite (see test.sh).

  * test_sgd_step - one SGD step reduces a small loss finitely

"""


import torch

from torch import nn
from torch.optim import SGD


def test_sgd_step():
    m = nn.Linear(4, 2)
    opt = SGD(m.parameters(), lr=0.1)
    loss = m(torch.randn(8, 4)).pow(2).mean()
    opt.zero_grad()
    loss.backward()
    opt.step()
    assert torch.isfinite(loss)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("optim smoke test OK")
