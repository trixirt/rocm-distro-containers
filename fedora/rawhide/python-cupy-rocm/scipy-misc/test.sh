#!/bin/sh
# scipy-misc: cupyx.scipy stats/spatial/interpolate/fftpack + remaining top-level scipy_tests.
# Framework (see ../plan.md): smoke -> time-boxed randomized pytest
# (JUnit XML) -> gate. status.json is written by the HOST-side run-family.sh
# from /test.log + /results.xml, not by this script.

date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-cupy-rocm python3-scipy python3-numpy python3-pytest 2>&1 | tee -a /test.log
python3 -c "import cupy; print('cupy', cupy.__version__, '| is_hip:', cupy.cuda.runtime.is_hip)" 2>&1 | tee -a /test.log

# --- smoke first (standalone, no pytest): fail -> skip the suite -------------
python3 /test_scipy-misc.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- skipping the full scipy-misc suite" | tee -a /test.log
    exit 1
fi

# --- the suite (staged upstream test tree, see the base image) ---------------
# Primary: /opt/cupy-tests -- the PyPI sdist of the installed cupy version,
# extracted in the base image. The SRPM's %prep tree does NOT carry tests/
# (rawhide builds cupy from a git-archive-style tarball where tests/ is
# export-ignored), so the BUILD-tree globs below are only fallbacks.
cd /opt/cupy-tests/tests 2>/dev/null || cd ~/rpmbuild/BUILD/python-cupy-rocm-*/cupy-*/tests 2>/dev/null || cd ~/rpmbuild/BUILD/cupy-*/tests 2>/dev/null || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

# Knobs (prefix = this family uppercased, dashes -> underscores, e.g. SCIPY_MISC):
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

# Targets: cupyx_tests/scipy_tests/stats_tests cupyx_tests/scipy_tests/spatial_tests cupyx_tests/scipy_tests/interpolate_tests cupyx_tests/scipy_tests/fftpack_tests cupyx_tests/scipy_tests/test_get_array_module.py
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
timeout --preserve-status -k 60 "$BUDGET" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$PERTTEST" --timeout-method=signal \
        --continue-on-collection-errors \
        --junitxml=/results.xml \
        -m "not slow and not multi_gpu" \
        cupyx_tests/scipy_tests/stats_tests cupyx_tests/scipy_tests/spatial_tests cupyx_tests/scipy_tests/interpolate_tests cupyx_tests/scipy_tests/fftpack_tests cupyx_tests/scipy_tests/test_get_array_module.py \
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
echo "=== scipy-misc-suite: budget=${BUDGET}s per-test=${PERTTEST}s pytest-rc=$rc failures-in-log=${nfail} ===" | tee -a /test.log
[ "$GATE_RC" -eq 0 ] && echo "SCIPY_MISC SUITE GATE: PASS" | tee -a /test.log || echo "SCIPY_MISC SUITE GATE: FAIL" | tee -a /test.log

# --- second pass (diagnosis): re-run ONLY the failed tests with -vv ----------
# A first-pass os._exit (a wedged test) can kill pytest before it prints the
# FAILURES section, so on a FAIL re-run just the failed tests (from the
# .pytest_cache) with -vv to capture the full assertion output.
if [ "$GATE_RC" -ne 0 ]; then
    echo "=== scipy-misc-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    # --last-failed-no-failures=all: when the first pass died abnormally
    # (no lastfailed cache written), re-run everything within the rerun
    # budget instead of deselecting all items (that's the 2026-12-30 manip
    # mode, where the diagnosis pass captured nothing).
    timeout --preserve-status -k 60 "$RERUN_BUDGET" \
        python3 -m pytest -vv --lf --last-failed-no-failures=all \
            --timeout="$PERTTEST" --timeout-method=signal \
            -m "not slow and not multi_gpu" \
            cupyx_tests/scipy_tests/stats_tests cupyx_tests/scipy_tests/spatial_tests cupyx_tests/scipy_tests/interpolate_tests cupyx_tests/scipy_tests/fftpack_tests cupyx_tests/scipy_tests/test_get_array_module.py \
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
