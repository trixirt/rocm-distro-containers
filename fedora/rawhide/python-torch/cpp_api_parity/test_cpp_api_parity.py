# SPDX-License-Identifier: BSD-3-Clause
"""C++/python API parity smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/cpp_api_parity suite (see test.sh).

  * test_cpp_api_import - torch._C (libtorch bindings) is present
  * test_aten_dispatch  - python 'a + b' and torch.ops.aten.add agree (the parity mechanism the suite checks)

"""


import torch


def test_cpp_api_import():
    import torch._C
    assert torch._C is not None


def test_aten_dispatch():
    a = torch.randn(4, 4)
    b = torch.randn(4, 4)
    torch.testing.assert_close(a + b, torch.ops.aten.add(a, b))


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("cpp_api_parity smoke test OK")
