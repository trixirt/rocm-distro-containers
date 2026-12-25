# SPDX-License-Identifier: BSD-3-Clause
"""Custom operators (torch.library) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/custom_operator suite (see test.sh).

  * test_custom_op_register_call - register a CPU op via torch.library and call it through the dispatcher

"""


import torch
import torch.library


def test_custom_op_register_call():
    lib = torch.library.Library("torch", "DEF")
    lib.define("smoke_square(Tensor self) -> Tensor")
    torch.library.impl("torch.smoke_square", "CPU", lambda x: x * x)
    out = torch.ops.torch.smoke_square(torch.tensor([2.0, 3.0]))
    torch.testing.assert_close(out, torch.tensor([4.0, 9.0]))


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("custom_operator smoke test OK")
