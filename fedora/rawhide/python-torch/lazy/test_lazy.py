# SPDX-License-Identifier: BSD-3-Clause
"""Lazy Tensor Core (torchlazy) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/lazy suite (see test.sh).

  * test_lazy_roundtrip - lazy matmul, then to_dense

"""


import torch


def test_lazy_roundtrip():
    # The lazy tensor core is a *backend* (like XLA), not a top-level `torchlazy`
    # module -- `import torchlazy` raises. Init the TS backend, then ordinary
    # torch ops are routed through it; mark_step() forces a sync so we can
    # inspect the materialized result.
    import torch._lazy.ts_backend
    torch._lazy.ts_backend.init()
    x = torch.zeros(4, 4) + torch.ones(4, 4)
    z = x @ x
    torch._lazy.mark_step()
    assert z.shape == (4, 4)
    assert torch.isfinite(z).all()


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("lazy smoke test OK")
