#!/usr/bin/env python3
"""One-shot generator for the python-cupy-rocm test families.

Writes, for each family: Dockerfile, run.sh, test.sh, test_<fam>.py.
Run once; afterwards the families are ordinary files (edit by hand).
"""
import os
import textwrap

ROOT = os.path.dirname(os.path.abspath(__file__))

# fam: (pytest targets relative to tests/, short description, smoke op body)
FAMILIES = {
    "core": (
        "cupy_tests/core_tests",
        "cupy core: memory pool, kernel, raw, fusion, dlpack, device.",
        '    x = cupy.arange(64, dtype="float32").reshape(8, 8)\n'
        '    y = x.T @ x\n'
        "    assert y.shape == (8, 8) and float(y.sum()) > 0.0",
    ),
    "math": (
        "cupy_tests/math_tests cupy_tests/binary_tests cupy_tests/logic_tests "
        "cupy_tests/functional_tests cupy_tests/polynomial_tests",
        "math/binary/logic/functional/polynomial elementwise routines.",
        '    x = cupy.exp(cupy.arange(8, dtype="float32"))\n'
        "    assert float(x.sum()) > 0.0",
    ),
    "manip": (
        "cupy_tests/manipulation_tests cupy_tests/indexing_tests cupy_tests/sorting_tests "
        "cupy_tests/statistics_tests cupy_tests/padding_tests cupy_tests/creation_tests",
        "manipulation, indexing, sorting, statistics, padding, creation.",
        "    a = cupy.concatenate([cupy.arange(4), cupy.arange(4) + 4])\n"
        "    assert a.shape == (8,) and int(cupy.argmax(a)) == 7",
    ),
    "linalg": (
        "cupy_tests/linalg_tests cupy_tests/test_cublas.py cupyx_tests/linalg_tests "
        "cupyx_tests/test_lapack.py cupyx_tests/test_cutensor.py",
        "cuSOLVER/LAPACK path: cupy.linalg, test_cublas, cupyx lapack/cutensor.",
        '    a = cupy.eye(8, dtype="float32") + 0.1 * cupy.arange(64, dtype="float32").reshape(8, 8)\n'
        "    assert cupy.linalg.inv(a).shape == (8, 8)",
    ),
    "random": (
        "cupy_tests/random_tests cupyx_tests/test_rsqrt.py",
        "cupy.random / rocrand-backed generators.",
        '    x = cupy.random.rand(16, 16, dtype="float32")\n'
        "    assert 0.0 < float(x.sum()) < 256.0",
    ),
    "fft": (
        "cupy_tests/fft_tests",
        "hipFFT-backed cupy.fft.",
        '    x = cupy.fft.fft(cupy.arange(16, dtype="float32"))\n'
        "    assert x.shape == (16,)",
    ),
    "cuda": (
        "cupy_tests/cuda_tests",
        "cupy.cuda API: stream, memory pool, pinned memory, nvrtc, function, events.",
        "    with cupy.cuda.Stream() as s:\n"
        '        x = cupy.ones(8, dtype="float32")\n'
        "        assert float(x.sum()) == 8.0\n"
        "    # top-level pool API (cupy.cuda.get_default_memory_pool is not in 14.1.1)\n"
        "    cupy.get_default_memory_pool().free_all_blocks()",
    ),
    "misc": (
        "cupy_tests/lib_tests cupy_tests/io_tests cupy_tests/misc_tests cupy_tests/testing_tests "
        "cupy_tests/test_init.py cupy_tests/test_ndim.py cupy_tests/test_numpy_interop.py "
        "cupy_tests/test_type_routines.py install_tests",
        "lib/io/misc/testing + top-level cupy tests + install_tests.",
        "    x = cupy.asnumpy(cupy.arange(4))\n"
        "    assert tuple(x.shape) == (4,)\n"
        "    y = cupy.from_numpy(x)\n"
        "    assert float(y.sum()) == 6.0",
    ),
    "scipy-sparse": (
        "cupyx_tests/scipy_tests/sparse_tests cupyx_tests/test_cusparse.py",
        "cupyx.scipy.sparse + cusparse (test_cusparse).",
        "    from cupyx.scipy.sparse import csr_matrix\n"
        '    s = csr_matrix(cupy.eye(8, dtype="float32"))\n'
        '    v = s @ cupy.ones((8, 1), dtype="float32")\n'
        "    assert tuple(v.shape) == (8, 1)",
    ),
    "scipy-signal": (
        "cupyx_tests/scipy_tests/signal_tests cupyx_tests/signal_tests",
        "cupyx.scipy.signal + cupyx.signal.",
        "    from cupyx.scipy.signal import fftconvolve\n"
        '    x = fftconvolve(cupy.ones(4, dtype="float32"), cupy.ones(4, dtype="float32"))\n'
        "    assert tuple(x.shape) == (7,)",
    ),
    "scipy-special": (
        "cupyx_tests/scipy_tests/special_tests",
        "cupyx.scipy.special (the largest scipy slice).",
        "    import cupyx.scipy.special as sp\n"
        '    x = sp.expit(cupy.arange(4, dtype="float32"))\n'
        "    assert tuple(x.shape) == (4,)",
    ),
    "scipy-linalg": (
        "cupyx_tests/scipy_tests/linalg_tests cupyx_tests/test_cusolver.py",
        "cupyx.scipy.linalg + cusolver (test_cusolver).",
        "    import cupyx.scipy.linalg as sla\n"
        '    x = sla.solve(cupy.eye(4, dtype="float32"), cupy.ones((4, 1), dtype="float32"))\n'
        "    assert tuple(x.shape) == (4, 1)",
    ),
    "scipy-ndimage": (
        "cupyx_tests/scipy_tests/ndimage_tests",
        "cupyx.scipy.ndimage.",
        "    import cupyx.scipy.ndimage as ndi\n"
        '    x = ndi.gaussian_filter(cupy.ones((5, 5, 5), dtype="float32"), 0.5)\n'
        "    assert tuple(x.shape) == (5, 5, 5)",
    ),
    "scipy-misc": (
        "cupyx_tests/scipy_tests/stats_tests cupyx_tests/scipy_tests/spatial_tests "
        "cupyx_tests/scipy_tests/interpolate_tests cupyx_tests/scipy_tests/fftpack_tests "
        "cupyx_tests/scipy_tests/test_get_array_module.py",
        "cupyx.scipy stats/spatial/interpolate/fftpack + remaining top-level scipy_tests.",
        "    import cupyx.scipy.spatial.distance as d\n"
        '    x = d.cdist(cupy.ones((3, 2), dtype="float32"), cupy.ones((4, 2), dtype="float32"))\n'
        "    assert tuple(x.shape) == (3, 4)",
    ),
    "jit": (
        "cupyx_tests/jit_tests",
        "cupyx.jit (hipRTC source JIT).",
        "    from cupyx import jit  # cupy.jit is not top-level in 14.1.1\n"
        "    @jit()\n"
        "    def double(x):\n"
        "        return x * 2\n"
        "\n"
        '    x = double(cupy.arange(8, dtype="float32"))\n'
        "    assert float(x[-1]) == 14.0",
    ),
    "distributed": (
        "cupyx_tests/distributed_tests",
        "cupyx.distributed (RCCL; needs a multi-process setup -- run-all skips it by default).",
        "    import cupyx.distributed  # noqa: F401  (init needs a multi-process env)",
    ),
    "tools": (
        "cupyx_tests/tools_tests cupyx_tests/profiler_tests cupyx_tests/test_cupyx.py "
        "cupyx_tests/test_optimize.py cupyx_tests/test_pinned_array.py "
        "cupyx_tests/test_runtime.py cupyx_tests/test_time.py example_tests",
        "cupyx tools/profiler + top-level cupyx tests + example_tests.",
        "    import cupyx.profiler\n"
        "    # profile() takes no args in 14.1.1 and 14.3\n"
        "    with cupyx.profiler.profile():\n"
        '        x = cupy.arange(16, dtype="float32")\n'
        "        x + 1",
    ),
    "typing": (
        "typing_tests cupy_tests/test_typing.py",
        "mypy stub tests (typing_tests + cupy_tests/test_typing.py; python3-mypy in the base).",
        "    import mypy\n"
        "    print(\"mypy\", mypy.__version__)",
    ),
}

DOCKERFILE = """# Thin @@FAM@@ test image on top of the shared cupy-test-base (which has the
# python3-cupy-rocm install + the staged tests/ source tree + the pytest
# plugins). @@FAM@@/run.sh builds the base first if it is missing or older
# than 2 days.
FROM cupy-test-base

COPY test_@@FAM@@.py /
COPY test.sh /

CMD ["/test.sh"]
"""

RUN_SH = """#!/bin/sh
# Runs the @@FAM@@ test. The shared logic (build the cupy-test-base image if
# it is missing or >2 days old, stage the host-side baseline, build the thin
# family image, run it on a GPU, and collect logs + status.json into
# ./output/) lives in ../base/run-family.sh. Invoke from this dir:
#   cd @@FAM@@ && ./run.sh
exec "$(cd "$(dirname "$0")" && pwd)/../base/run-family.sh" "$@"
"""

# Token-based template (@@FAM@@ etc., substituted in main()) so the shell
# code keeps its literal ${...} braces untouched.
TEST_SH = """#!/bin/sh
# @@FAM@@: @@DESC@@
# Framework (see ../plan.md): smoke -> time-boxed randomized pytest
# (JUnit XML) -> gate. status.json is written by the HOST-side run-family.sh
# from /test.log + /results.xml, not by this script.

date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-cupy-rocm python3-scipy python3-numpy python3-pytest 2>&1 | tee -a /test.log
python3 -c "import cupy; print('cupy', cupy.__version__, '| is_hip:', cupy.cuda.runtime.is_hip)" 2>&1 | tee -a /test.log

# --- smoke first (standalone, no pytest): fail -> skip the suite -------------
python3 /test_@@FAM@@.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- skipping the full @@FAM@@ suite" | tee -a /test.log
    exit 1
fi

# --- the suite (staged upstream test tree, see the base image) ---------------
# Primary: /opt/cupy-tests -- the PyPI sdist of the installed cupy version,
# extracted in the base image. The SRPM's %prep tree does NOT carry tests/
# (rawhide builds cupy from a git-archive-style tarball where tests/ is
# export-ignored), so the BUILD-tree globs below are only fallbacks.
cd /opt/cupy-tests/tests 2>/dev/null || \
cd ~/rpmbuild/BUILD/python-cupy-rocm-*/cupy-*/tests 2>/dev/null || \
cd ~/rpmbuild/BUILD/cupy-*/tests 2>/dev/null || \
{ echo "staged test tree not found" | tee -a /test.log; exit 1; }

# Knobs (prefix = this family uppercased, dashes -> underscores, e.g. @@FAMUP@@):
#   ${FAM}_BUDGET_S         total wall-clock budget (default 3600 s). Hitting
#                           the budget is best-effort coverage, NOT a failure.
#   ${FAM}_PERTEST_S        per-test watchdog (default 120 s) -- a hung test is
#                           killed here, not left to hang the run.
#   ${FAM}_SEED             pin the pytest-randomly order to reproduce a run.
#   ${FAM}_RERUN_BUDGET_S   budget for the second (diagnosis) pass (600 s).
#   ${FAM}_DEBUG=1          drop to a bash shell on failure (interactive).
FAM=$(basename "$(ls /test_*.py | head -1)" .py | sed 's/^test_//' | tr 'a-z-' 'A-Z_')
BUDGET=$(printenv ${FAM}_BUDGET_S 2>/dev/null);        BUDGET=${BUDGET:-3600}
PERTTEST=$(printenv ${FAM}_PERTEST_S 2>/dev/null);     PERTTEST=${PERTTEST:-120}
RERUN_BUDGET=$(printenv ${FAM}_RERUN_BUDGET_S 2>/dev/null); RERUN_BUDGET=${RERUN_BUDGET:-600}
seed_flags=
[ -n "$(printenv ${FAM}_SEED 2>/dev/null)" ] && seed_flags="--randomly-seed=$(printenv ${FAM}_SEED)"

# Targets: @@TARGETS@@
# -m "not slow and not multi_gpu": registered markers (pyproject.toml).
#   slow = the memory/compute-heavy tests (they OOM on 32 GiB GPUs and a
#   wedged one stuck in a GPU op force-kills the whole run); multi_gpu =
#   needs more than one visible device.
# --continue-on-collection-errors: without it, ONE incompatible test file
# (e.g. a pytest-9 vs cupy-14.1.1 parametrize bug) aborts the whole family
# with zero tests run. Collection errors are still counted -> FAIL, triage
# them (upstream test-suite vs the distro's pytest, not necessarily cupy).
# --timeout-method=signal: the thread method cannot interrupt a test wedged
# in C code; on 2026-12-30 (manip) it let a timed-out hipcc JIT compile take
# the whole session down mid-run, no final summary, no lastfailed cache.
timeout --preserve-status -k 60 "$BUDGET" \\
    python3 -m pytest -v \\
        $seed_flags \\
        --timeout="$PERTTEST" --timeout-method=signal \\
        --continue-on-collection-errors \\
        --junitxml=/results.xml \\
        -m "not slow and not multi_gpu" \\
        @@TARGETS@@ \\
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

# pytest rc: 0=all pass  1=has failures  124/137=budget/kill hit (expected,
# count the FAILED lines)  2=interrupted  3=internal error  4=usage  5=none.
nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       GATE_RC=0 ;;
  1)       GATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && GATE_RC=1 || GATE_RC=0 ;;
  *)       GATE_RC=1 ;;
esac
echo "=== @@FAM@@-suite: budget=${BUDGET}s per-test=${PERTTEST}s pytest-rc=$rc failures-in-log=${nfail} ===" | tee -a /test.log
[ "$GATE_RC" -eq 0 ] && echo "@@FAMUP@@ SUITE GATE: PASS" | tee -a /test.log || echo "@@FAMUP@@ SUITE GATE: FAIL" | tee -a /test.log

# --- second pass (diagnosis): re-run ONLY the failed tests with -vv ----------
# A first-pass os._exit (a wedged test) can kill pytest before it prints the
# FAILURES section, so on a FAIL re-run just the failed tests (from the
# .pytest_cache) with -vv to capture the full assertion output.
if [ "$GATE_RC" -ne 0 ]; then
    echo "=== @@FAM@@-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    # --last-failed-no-failures=all: when the first pass died abnormally
    # (no lastfailed cache written), re-run everything within the rerun
    # budget instead of deselecting all items (that's the 2026-12-30 manip
    # mode, where the diagnosis pass captured nothing).
    timeout --preserve-status -k 60 "$RERUN_BUDGET" \\
        python3 -m pytest -vv --lf --last-failed-no-failures=all \\
            --timeout="$PERTTEST" --timeout-method=signal \\
            -m "not slow and not multi_gpu" \\
            @@TARGETS@@ \\
            2>&1 | tee -a /test.log
fi

# Drop to a shell only for manual debugging (${FAM}_DEBUG=1). Otherwise exit
# with the gate code so `docker wait` in run-family.sh returns.
if [ "$(printenv ${FAM}_DEBUG 2>/dev/null)" = "1" ]; then
    echo "${FAM}_DEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log /results.xml . (run-family.sh already copies them)" | tee -a /test.log
exit "$GATE_RC"
"""

SMOKE = """import sys

import cupy


def main() -> int:
    print("cupy", cupy.__version__, "| is_hip:", cupy.cuda.runtime.is_hip)
    # NOTE: no device NAME here -- cupy 14.x has no cupy.cuda.get_device_name
    # (and no Device.name property); the name is already in the rocminfo
    # section of /test.log. Keep the smoke API surface version-stable so it
    # runs against both the rawhide cupy and test-RPM overrides.
    dev = cupy.cuda.Device()
    print("device", dev.id)
@@BODY@@
    print("SMOKE OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
"""


def render(tmpl: str, fam: str, fam_up: str, targets: str, desc: str, body: str) -> str:
    return (tmpl.replace("@@FAMUP@@", fam_up)
               .replace("@@TARGETS@@", targets)
               .replace("@@DESC@@", desc)
               .replace("@@BODY@@", body)
               .replace("@@FAM@@", fam))


def main() -> None:
    for fam, (targets, desc, body) in FAMILIES.items():
        fam_up = fam.upper().replace("-", "_")
        d = os.path.join(ROOT, fam)
        os.makedirs(d, exist_ok=True)
        files = {
            "Dockerfile": render(DOCKERFILE, fam, fam_up, targets, desc, body),
            "run.sh": render(RUN_SH, fam, fam_up, targets, desc, body),
            "test.sh": render(TEST_SH, fam, fam_up, targets, desc, body),
            f"test_{fam}.py": render(SMOKE, fam, fam_up, targets, desc, body),
        }
        for name, content in files.items():
            p = os.path.join(d, name)
            with open(p, "w") as f:
                f.write(content)
            os.chmod(p, 0o755 if name.endswith(".sh") else 0o644)
        print("wrote", d)
    print(f"{len(FAMILIES)} families generated")


if __name__ == "__main__":
    main()
