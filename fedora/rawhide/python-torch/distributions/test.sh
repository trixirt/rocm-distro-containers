#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

# torch.distributions smoke tests (standalone mode so the gate does not itself
# need pytest):
#   test_normal_sample_logprob - sample + log_prob on a small Normal
python3 /test_distributions.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full distributions suite" | tee -a /test.log
    exit 1
fi

# Smoke passed: gate the full upstream distributions suite from the staged
# source tree.
cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/distributions || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

# --- Full distributions suite: time-boxed + randomized ----------------------
# Same approach as the nn / autograd / ao / optim / fx / jit / lazy suites:
#   DIST_BUDGET_S       total wall-clock budget (default 3600 s = 1 h). Hitting
#                       it is EXPECTED (best-effort coverage), not a failure.
#   DIST_PERTEST_S      per-test watchdog (default 120 s) -- kills a single
#                       hung test instead of letting it hang CI.
#   DIST_SEED           pin the random order to reproduce one run (optional).
#   DIST_RERUN_BUDGET_S budget for the diagnosis (second) pass (default 600 s).
# Coverage: python3-pytest-randomly shuffles the order, so each bounded run
# exercises a different slice; repeated runs accumulate full coverage over time.
# -k "not slow" keeps the memory/compute-heavy tests out (they OOM on smaller
# GPUs and a wedged one in a GPU op force-kills the run) -- drop it if this
# suite has no such tests and you want them included.
DIST_BUDGET_S=${DIST_BUDGET_S:-3600}
DIST_PERTEST_S=${DIST_PERTEST_S:-120}
DIST_RERUN_BUDGET_S=${DIST_RERUN_BUDGET_S:-600}
seed_flags=
[ -n "${DIST_SEED:-}" ] && seed_flags="--randomly-seed=${DIST_SEED}"

timeout --preserve-status -k 60 "$DIST_BUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$DIST_PERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

# pytest rc: 0=all pass  1=has failures  124/137=budget/kill hit (expected)
#  2=interrupted  3=internal error  4=usage error  5=no tests collected.
# For a budget hit (run cut off before pytest's own summary) count failures
# straight from the log; pytest prints a "FAILED <test>" line per failure.
nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       DIST_GATE_RC=0 ;;
  1)       DIST_GATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && DIST_GATE_RC=1 || DIST_GATE_RC=0 ;;
  *)       DIST_GATE_RC=1 ;;
esac
echo "=== distributions-suite: budget=${DIST_BUDGET_S}s per-test=${DIST_PERTEST_S}s pytest-rc=$rc failures-in-log=${nfail} ===" | tee -a /test.log
[ "$DIST_GATE_RC" -eq 0 ] && echo "DISTRIBUTIONS SUITE GATE: PASS" | tee -a /test.log || echo "DISTRIBUTIONS SUITE GATE: FAIL" | tee -a /test.log

# --- Second pass (diagnosis): re-run ONLY the failed tests with -vv ---------
# The first pass's os._exit (a wedged test) kills pytest before it prints the
# FAILURES section, so the *why* of a failure is often missing from the log.
# If the gate failed, re-run just those tests (from .pytest_cache) with -vv to
# capture full assertion output. Runs only when there's a failure to diagnose;
# --last-failed-no-failures=none keeps it a no-op if the FAIL was an error (no
# collected failures). -k "not slow" keeps the OOM-prone tests out.
if [ "$DIST_GATE_RC" -ne 0 ]; then
    echo "=== distributions-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$DIST_RERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$DIST_PERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

# Drop to a shell only for manual debugging (DIST_DEBUG=1). Otherwise exit with
# the gate code so `docker wait` in run.sh returns (the old unconditional `bash`
# at the end is what left a container sitting around for days after the tests
# finished).
if [ "${DIST_DEBUG:-0}" = "1" ]; then
    echo "DIST_DEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$DIST_GATE_RC"
