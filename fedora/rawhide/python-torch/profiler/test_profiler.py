# SPDX-License-Identifier: BSD-3-Clause
"""Profiler (torch.profiler) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/profiler suite (see test.sh).

  * test_profiler_runs - a CPU profiling context captures ops

"""


import torch
from torch.profiler import ProfilerActivity, profile


def test_profiler_runs():
    with profile(activities=[ProfilerActivity.CPU]) as prof:
        torch.randn(16, 16) @ torch.randn(16, 16)
    assert len(prof.key_averages()) > 0


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("profiler smoke test OK")
