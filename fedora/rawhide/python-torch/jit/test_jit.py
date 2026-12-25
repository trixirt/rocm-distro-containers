# SPDX-License-Identifier: BSD-3-Clause
"""TorchScript (torch.jit) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/jit suite (see test.sh).

  * test_jit_script_small - script a small function and run it

"""


import torch


def test_jit_script_small():
    @torch.jit.script
    def f(x: torch.Tensor, w: torch.Tensor) -> torch.Tensor:
        return torch.relu(x @ w)

    out = f(torch.randn(4, 3), torch.ones(3, 2))
    assert out.shape == (4, 2)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("jit smoke test OK")
