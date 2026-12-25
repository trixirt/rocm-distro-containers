# SPDX-License-Identifier: BSD-3-Clause
"""Distributed (single-process gloo probe) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/distributed suite (see test.sh).

  * test_distributed_imports - torch.distributed imports cleanly
  * test_gloo_single_process - 1-process gloo group: init, all_reduce, destroy (the substrate of the whole suite)

"""


import tempfile

import torch


def test_distributed_imports():
    import torch.distributed as dist
    assert dist is not None


def test_gloo_single_process():
    import pytest
    import torch.distributed as dist
    # The Fedora python3-torch build may not ship the gloo backend (it is a
    # separate -devel package). Skip cleanly if it is missing rather than
    # failing the whole family.
    try:
        backends = dist.get_available_backends()
    except Exception:
        backends = []
    if "gloo" not in backends:
        pytest.skip(f"gloo backend not available (backends={backends})")
    with tempfile.TemporaryDirectory() as d:
        dist.init_process_group(
            backend="gloo", init_method="file://" + d + "/init",
            world_size=1, rank=0)
        t = torch.ones(4)
        dist.all_reduce(t)
        dist.destroy_process_group()
    assert torch.allclose(t, torch.ones(4))


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("distributed smoke test OK")
