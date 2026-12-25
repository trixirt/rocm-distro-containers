# SPDX-License-Identifier: BSD-3-Clause
"""Higher-order ops (HOP infra) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/higher_order_ops suite (see test.sh).

  * test_hop_imports - torch._higher_order_ops imports cleanly
  * test_jvp_small   - a HOP-backed transformation (jvp) runs

"""


import torch


def test_hop_imports():
    import torch._higher_order_ops
    assert torch._higher_order_ops is not None


def test_jvp_small():
    import torch.func
    (y,) = torch.func.jvp(lambda x: x ** 2, (torch.tensor(3.0),),
                          (torch.tensor(1.0),))
    assert y.item() == 9.0


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("higher_order_ops smoke test OK")
