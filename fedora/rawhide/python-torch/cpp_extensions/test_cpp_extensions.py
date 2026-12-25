# SPDX-License-Identifier: BSD-3-Clause
"""C++/CUDA extension building (torch.utils.cpp_extension) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/cpp_extensions suite (see test.sh).

  * test_cpp_extension_imports - CppExtension + load_inline import cleanly
  * test_load_inline_add     - JIT-build a trivial C++ op (exercises the gcc-c++ + python3-devel runtime-JIT chain)

"""


import torch


def test_cpp_extension_imports():
    from torch.utils.cpp_extension import CppExtension, load_inline
    assert CppExtension is not None
    assert load_inline is not None


def test_load_inline_add():
    from torch.utils.cpp_extension import load_inline
    mod = load_inline(
        name="smoke_add",
        cpp_sources="add(torch::Tensor a, torch::Tensor b) { return a + b; }",
        functions=["add"],
        with_cuda=False,
        verbose=False,
    )
    out = mod.add(torch.ones(4), torch.ones(4))
    assert torch.allclose(out, torch.full((4,), 2.0))


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("cpp_extensions smoke test OK")
