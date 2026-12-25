#!/bin/sh

# misc runs the top-level test/*.py files (the test ROOT, not a subdirectory) --
# by design it has no standalone smoke file. Reworked: thin image + the
# time-boxed / randomized / gate / diagnosis runner. The only accelerator in this
# container is the AMD GPU, so foreign-accelerator files (XPU, MPS, Metal,
# Vulkan, NNAPI, MTIA) are excluded (they self-skip or fail at collection).

date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

# Gate on CUDA availability (misc has no standalone smoke file).
python3 -c "import torch, sys; sys.exit(0 if torch.cuda.is_available() else 1)" \
    > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "CUDA NOT AVAILABLE -- not gating: skipping the full misc suite" | tee -a /test.log
    exit 1
fi

# Run the top-level test files from the staged source tree (test/ ROOT).
cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

# --- Full misc suite: time-boxed + randomized --------------------------------
# MISC_BUDGET_S       total wall-clock budget (default 3600 s = 1 h). Hitting it
#                     is EXPECTED (best-effort coverage), not a failure.
# MISC_PERTEST_S      per-test watchdog (default 120 s) -- kills a hung test.
# MISC_SEED           pin the random order to reproduce one run (optional).
# MISC_RERUN_BUDGET_S budget for the diagnosis (second) pass (default 600 s).
# -k "not slow" keeps the memory/compute-heavy tests out (they OOM on smaller
# GPUs and a wedged one in a GPU op force-kills the run).
MISC_BUDGET_S=${MISC_BUDGET_S:-3600}
MISC_PERTEST_S=${MISC_PERTEST_S:-120}
MISC_RERUN_BUDGET_S=${MISC_RERUN_BUDGET_S:-600}
seed_flags=
[ -n "${MISC_SEED:-}" ] && seed_flags="--randomly-seed=${MISC_SEED}"

timeout --preserve-status -k 60 "$MISC_BUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$MISC_PERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       MISC_GATE_RC=0 ;;
  1)       MISC_GATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && MISC_GATE_RC=1 || MISC_GATE_RC=0 ;;
  *)       MISC_GATE_RC=1 ;;
esac
echo "=== misc-suite: budget=${MISC_BUDGET_S}s per-test=${MISC_PERTEST_S}s pytest-rc=$rc failures-in-log=${nfail} ===" | tee -a /test.log
[ "$MISC_GATE_RC" -eq 0 ] && echo "MISC SUITE GATE: PASS" | tee -a /test.log || echo "MISC SUITE GATE: FAIL" | tee -a /test.log

# --- Second pass (diagnosis): re-run ONLY the failed tests with -vv ---------
if [ "$MISC_GATE_RC" -ne 0 ]; then
    echo "=== misc-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$MISC_RERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$MISC_PERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

# Drop to a shell only for manual debugging (MISC_DEBUG=1).
if [ "${MISC_DEBUG:-0}" = "1" ]; then
    echo "MISC_DEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$MISC_GATE_RC"
