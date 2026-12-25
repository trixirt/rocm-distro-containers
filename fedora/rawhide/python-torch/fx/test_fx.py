# SPDX-License-Identifier: BSD-3-Clause
"""FX smoke test: the FX graph IR (torch.fx).

Small, self-contained pytest file (style of the python-triton backend
smoke series). FX is CPU-only by design, so there is no GPU test. Will be
copied back into the python-torch package as a SourceNN smoke test run
from %check. In the docker lane these smoke tests GATE the full run of
the upstream test/fx suite (see test.sh).

  * test_fx_imports       - torch.fx + symbolic_trace import cleanly
  * test_symbolic_trace   - a small nn module traces, the GraphModule runs,
                            its output matches the original, and the graph
                            contains the traced ops
"""

import torch

from torch import nn


class _Traceable(nn.Module):
    def __init__(self):
        super().__init__()
        self.fc1 = nn.Linear(8, 16)
        self.fc2 = nn.Linear(16, 4)

    def forward(self, x):
        return self.fc2(torch.relu(self.fc1(x)))


def test_fx_imports():
    import torch.fx
    # torch.fx.symbolic_trace is a *function* in the torch.fx namespace (not a
    # submodule), so `import torch.fx.symbolic_trace` raises; just check it's
    # present on the package.
    assert torch.fx.GraphModule is not None
    assert hasattr(torch.fx, 'symbolic_trace')


def test_symbolic_trace():
    m = _Traceable()
    gm = torch.fx.symbolic_trace(m)
    x = torch.randn(4, 8)
    torch.testing.assert_close(gm(x), m(x))
    assert any(n.target == "relu" for n in gm.graph.nodes)


if __name__ == "__main__":
    test_fx_imports()
    test_symbolic_trace()
    print("fx smoke test OK")
