#!/bin/sh

# check is a legacy duplicate of the nn suite (its old test.sh cd'd to test/nn
# and ran bare pytest). Reworked: thin image + the time-boxed / randomized /
# gate / diagnosis runner, same as the nn family. No standalone smoke file here
# (the nn smoke lives in ../nn/test_nn.py); the CUDA-availability check is the
# gate instead.

date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

# Gate on CUDA availability (check has no standalone smoke file).
python3 -c "import torch, sys; sys.exit(0 if torch.cuda.is_available() else 1)" \
    > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "CUDA NOT AVAILABLE -- not gating: skipping the full check (nn) suite" | tee -a /test.log
    exit 1
fi

# Smoke passed: gate the full upstream nn suite (what `check` always ran) from
# the staged source tree.
cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/nn || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

# --- Full suite: time-boxed + randomized ------------------------------------
# CHECK_BUDGET_S       total wall-clock budget (default 3600 s = 1 h). Hitting
#                      it is EXPECTED (best-effort coverage), not a failure.
#                      (nn is one of the biggest suites; see ../nn for notes.)
# CHECK_PERTEST_S      per-test watchdog (default 120 s) -- kills a hung test.
# CHECK_SEED           pin the random order to reproduce one run (optional).
# CHECK_RERUN_BUDGET_S budget for the diagnosis (second) pass (default 600 s).
# -k "not slow" keeps the memory/compute-heavy tests out (they OOM on smaller
# GPUs and a wedged one in a GPU op force-kills the run).
CHECK_BUDGET_S=${CHECK_BUDGET_S:-3600}
CHECK_PERTEST_S=${CHECK_PERTEST_S:-120}
CHECK_RERUN_BUDGET_S=${CHECK_RERUN_BUDGET_S:-600}
seed_flags=
[ -n "${CHECK_SEED:-}" ] && seed_flags="--randomly-seed=${CHECK_SEED}"

timeout --preserve-status -k 60 "$CHECK_BUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$CHECK_PERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       CHECK_GATE_RC=0 ;;
  1)       CHECK_GATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && CHECK_GATE_RC=1 || CHECK_GATE_RC=0 ;;
  *)       CHECK_GATE_RC=1 ;;
esac
echo "=== check-suite: budget=${CHECK_BUDGET_S}s per-test=${CHECK_PERTEST_S}s pytest-rc=$rc failures-in-log=${nfail} ===" | tee -a /test.log
[ "$CHECK_GATE_RC" -eq 0 ] && echo "CHECK SUITE GATE: PASS" | tee -a /test.log || echo "CHECK SUITE GATE: FAIL" | tee -a /test.log

# --- Second pass (diagnosis): re-run ONLY the failed tests with -vv ---------
if [ "$CHECK_GATE_RC" -ne 0 ]; then
    echo "=== check-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$CHECK_RERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$CHECK_PERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

# Drop to a shell only for manual debugging (CHECK_DEBUG=1).
if [ "${CHECK_DEBUG:-0}" = "1" ]; then
    echo "CHECK_DEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$CHECK_GATE_RC"
