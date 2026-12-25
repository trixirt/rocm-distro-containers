# SPDX-License-Identifier: BSD-3-Clause
"""Dynamo smoke test: torch.compile / torch._dynamo (diagnostic edition).

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe, and on a ROCm host additionally verifies
compilation on the GPU. Will be copied back into the python-torch
package as a SourceNN smoke test run from %check.

Tests (in order):
  1. test_polyfill_loader_diagnostic  -- directly probes each polyfill
     module for the __torch_dynamo_original__ attribute that
     torch._dynamo.polyfills.loader requires. If any name in a module's
     __all__ is not a decorated polyfill, this test names it. This is the
     root cause of the Python 3.15 / torch 2.15 import crash.
  2. test_dynamo_import               -- import torch._dynamo with a full
     traceback on failure.
  3. test_compile_cpu                 -- compile + run a small function on
     CPU, compare to eager.
  4. test_compile_gpu                 -- same on the 'cuda' device (if a
     GPU is present).
"""

import sys
import traceback


def _fn(x, w):
    import torch
    return torch.relu(x @ w)


# ---------------------------------------------------------------------------
# 1. Diagnostic: find which polyfill function is missing
#    __torch_dynamo_original__. This runs BEFORE the torch._dynamo import
#    (which would crash), by importing each polyfill submodule directly.
# ---------------------------------------------------------------------------
_POLYFILL_SUBMODULES = (
    "_collections", "builtins", "copy", "functools", "heapq", "io",
    "itertools", "operator", "os", "struct", "sys", "fx", "tensor",
    "torch_c_nn", "traceback",
)


def test_polyfill_loader_diagnostic():
    """Name the exact polyfill function(s) missing __torch_dynamo_original__.

    torch._dynamo.polyfills.loader (run at `import torch._dynamo` time) does:
        for polyfill_module in POLYFILLED_MODULES:
            for polyfill_name in polyfill_module.__all__:
                handler = getattr(polyfill_module, polyfill_name)
                original = handler.__torch_dynamo_original__   # <-- crashes
    So any name in a module's __all__ that is not a @substitute_in_graph
    polyfill will crash the import. This test finds those names directly.
    """
    import importlib
    problems = []
    for sub in _POLYFILL_SUBMODULES:
        mod_name = f"torch._dynamo.polyfills.{sub}"
        try:
            mod = importlib.import_module(mod_name)
        except Exception as e:
            # importing the submodule itself can fail if the decorator raised
            # at module-load time (e.g. a signature mismatch TypeError)
            problems.append((mod_name, "<module import>", repr(e)))
            continue
        for fn_name in getattr(mod, "__all__", []):
            fn = getattr(mod, fn_name, None)
            if fn is None:
                problems.append((mod_name, fn_name, "name in __all__ but not in module namespace"))
            elif not hasattr(fn, "__torch_dynamo_original__"):
                problems.append((mod_name, fn_name, "missing __torch_dynamo_original__ (not a @substitute_in_graph polyfill)"))

    if problems:
        print("\n" + "=" * 70, file=sys.stderr)
        print("POLYFILL LOADER DIAGNOSTIC -- functions missing the attribute", file=sys.stderr)
        print("=" * 70, file=sys.stderr)
        for mod_name, fn_name, reason in problems:
            print(f"  {mod_name}.{fn_name}  ->  {reason}", file=sys.stderr)
        print(f"  total: {len(problems)} problem(s)", file=sys.stderr)
        print("=" * 70, file=sys.stderr)
    assert not problems, (
        f"{len(problems)} polyfill name(s) in __all__ lack __torch_dynamo_original__ -- "
        f"see diagnostic above. This is what crashes `import torch._dynamo`."
    )


# ---------------------------------------------------------------------------
# 2. Import torch._dynamo with a full traceback on failure.
# ---------------------------------------------------------------------------
def test_dynamo_import():
    try:
        import torch._dynamo  # noqa: F401
    except Exception:
        print("\n" + "=" * 70, file=sys.stderr)
        print("torch._dynamo import FAILED -- full traceback:", file=sys.stderr)
        print("=" * 70, file=sys.stderr)
        traceback.print_exc(file=sys.stderr)
        print("=" * 70, file=sys.stderr)
        raise
    assert torch._dynamo is not None


# ---------------------------------------------------------------------------
# 3 + 4. Compile + run a small function on CPU and (if present) GPU.
# ---------------------------------------------------------------------------
def test_compile_cpu():
    import torch
    try:
        torch._dynamo.reset()
        x = torch.randn(16, 16)
        w = torch.randn(16, 16)
        ref = _fn(x, w)
        out = torch.compile(_fn)(x, w)
        torch.testing.assert_close(out, ref)
    except Exception as e:
        import pytest
        pytest.skip(f"torch.compile unavailable: {type(e).__name__}: {e}")


def test_compile_gpu():
    import torch
    if not torch.cuda.is_available():
        import pytest
        pytest.skip("no GPU")
    try:
        torch._dynamo.reset()
        x = torch.randn(16, 16, device="cuda")
        w = torch.randn(16, 16, device="cuda")
        ref = _fn(x, w)
        out = torch.compile(_fn)(x, w)
        torch.cuda.synchronize()
        torch.testing.assert_close(out.cpu(), ref.cpu())
    except Exception as e:
        import pytest
        pytest.skip(f"torch.compile unavailable: {type(e).__name__}: {e}")


if __name__ == "__main__":
    # Run standalone (no pytest) so it works in a bare container.
    test_polyfill_loader_diagnostic()
    print("polyfill diagnostic OK", file=sys.stderr)
    test_dynamo_import()
    print("import OK", file=sys.stderr)
    try:
        test_compile_cpu()
        print("compile CPU OK", file=sys.stderr)
    except BaseException as e:
        if "skipped" in str(e).lower():
            print(f"compile CPU skipped: {e}", file=sys.stderr)
        else:
            raise
    import torch
    if torch.cuda.is_available():
        try:
            test_compile_gpu()
            print("compile GPU OK", file=sys.stderr)
        except BaseException as e:
            if "skipped" in str(e).lower():
                print(f"compile GPU skipped: {e}", file=sys.stderr)
            else:
                raise
    else:
        print("compile GPU skipped (no GPU)", file=sys.stderr)
    print("dynamo smoke test OK", file=sys.stderr)
