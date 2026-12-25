# SPDX-License-Identifier: BSD-3-Clause
"""Python-native function registration smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/python_native suite (see test.sh).

  * test_python_native_register - register a native op from python (the mechanism the suite exercises)

"""


import torch
import torch.library


def test_python_native_register():
    lib = torch.library.Library("torch", "DEF")
    lib.define("smoke_neg2.Tensor: Tensor")
    torch.library.impl("torch.smoke_neg2", "CPU", lambda x: -2 * x)
    out = torch.ops.torch.smoke_neg2(torch.tensor([1.0]))
    assert out.item() == -2.0


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("python_native smoke test OK")
