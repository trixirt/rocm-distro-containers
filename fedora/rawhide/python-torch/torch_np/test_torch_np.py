# SPDX-License-Identifier: BSD-3-Clause
"""Numpy interop smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/torch_np suite (see test.sh).

  * test_numpy_interop - from_numpy / numpy() round trip

"""


import torch


def test_numpy_interop():
    import numpy as np
    t = torch.from_numpy(np.ones(4, dtype="float32"))
    assert t.shape == (4,)
    arr = t.numpy()
    assert arr.sum() == 4.0


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("torch_np smoke test OK")
