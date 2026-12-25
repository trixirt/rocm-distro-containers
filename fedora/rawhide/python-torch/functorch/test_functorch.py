# SPDX-License-Identifier: BSD-3-Clause
"""Functorch (torch.func) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/functorch suite (see test.sh).

  * test_vmap_small - vmap over a small matmul

"""


import torch


def test_vmap_small():
    import torch.func
    f = lambda x: x @ torch.ones(3, 3)
    ys = torch.func.vmap(f)(torch.randn(5, 2, 3))
    assert ys.shape == (5, 2, 3)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("functorch smoke test OK")
