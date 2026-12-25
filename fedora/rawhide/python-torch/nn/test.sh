#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

# NN smoke tests (to be copied back into python-torch as a SourceNN smoke
# test, like the python-triton backend series); standalone mode so the
# gate does not itself need pytest:
#   test_nn_imports - torch.nn + functional import cleanly
#   test_mlp_cpu    - small MLP forward + backward on CPU
#   test_mlp_gpu    - same MLP on the ROCm GPU vs CPU reference (skip w/o GPU)
python3 /test_nn.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full nn suite" | tee -a /test.log
    exit 1
fi

# Smoke passed: gate the full upstream nn suite from the staged source
# tree (staging method from ../check/).
cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/nn || { echo "staged test tree not found" | tee -a /test.log; exit 1; }
# test_fa3.py / test_fa4.py exercise the FA3/FA4 backends, which are NOT built
# (spec sets USE_FLASH_ATTENTION=OFF), and they use a bare sibling import
# (from _fa_test_common import ...) that breaks pytest's default 'prepend'
# import mode and aborts collection of the entire suite. Exclude them.
# --- Full nn suite: time-boxed + randomized -------------------------------
# NN_BUDGET_S   total wall-clock budget for the whole run.  Default 3600 (1 h).
# NN_PERTEST_S  per-test timeout.  Default 120 s.  A single never-finishing
#               test (the earlier 2-day stall) is killed here, not left to
#               hang CI.
# NN_SEED       pin the random order to reproduce one specific run (optional).
#
# Coverage: python3-pytest-randomly (installed in the Dockerfile) shuffles the
# test order, so each bounded run exercises a *different* slice of the suite.
# Run this repeatedly (e.g. every CI pass) and the union covers the whole
# suite over time. Hitting the time budget is EXPECTED (best-effort coverage)
# and is NOT a failure on its own -- only real test failures gate the run.
NN_BUDGET_S=${NN_BUDGET_S:-3600}
NN_PERTEST_S=${NN_PERTEST_S:-120}
# NN_RERUN_BUDGET_S: budget for the second (diagnosis) pass, which re-runs only
#   the failed tests. Small (default 600s) since it's a handful of tests.
NN_RERUN_BUDGET_S=${NN_RERUN_BUDGET_S:-600}
seed_flags=
[ -n "${NN_SEED:-}" ] && seed_flags="--randomly-seed=${NN_SEED}"

# -k "not slow": the 'slow' convolution backends (test_conv_backend_slow* and
#   test_slow_conv*) are the memory/compute-heavy ones. They OOM on anything
#   under ~64 GiB (this 44 GiB box hit "free: 0, total: 44 GiB"), and a wedged
#   one stuck in a GPU op force-kills the whole run (thread timeout -> os._exit).
#   VRAM is device-size-dependent and we run on many GPUs, so skip them portably
#   rather than guessing which box has enough headroom.
timeout --preserve-status -k 60 "$NN_BUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$NN_PERTEST_S" --timeout-method=thread \
        --ignore=attention/test_fa3.py \
        --ignore=attention/test_fa4.py \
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
  0)       NN_GATE_RC=0 ;;
  1)       NN_GATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && NN_GATE_RC=1 || NN_GATE_RC=0 ;;
  *)       NN_GATE_RC=1 ;;
esac
echo "=== nn-suite: budget=${NN_BUDGET_S}s per-test=${NN_PERTEST_S}s pytest-rc=$rc failures-in-log=${nfail} ===" | tee -a /test.log
[ "$NN_GATE_RC" -eq 0 ] && echo "NN SUITE GATE: PASS" | tee -a /test.log || echo "NN SUITE GATE: FAIL" | tee -a /test.log

# --- Second pass (diagnosis): re-run ONLY the failed tests with -vv ---------
# The first pass's os._exit (a wedged test) kills pytest before it prints the
# FAILURES section, so the *why* of a failure is often missing from the log.
# If the gate failed, re-run just those tests (from .pytest_cache) with -vv to
# capture full assertion output. Runs only when there's a failure to diagnose;
# --last-failed-no-failures=none keeps it a no-op if the FAIL was an error (no
# collected failures). -k "not slow" keeps the OOM convs out so it can't wedge.
if [ "$NN_GATE_RC" -ne 0 ]; then
    echo "=== nn-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$NN_RERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$NN_PERTEST_S" --timeout-method=thread \
            --ignore=attention/test_fa3.py \
            --ignore=attention/test_fa4.py \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

# Drop to a shell only for manual debugging (NN_DEBUG=1). Otherwise exit with
# the gate code so `docker wait` in run.sh returns -- the old unconditional
# `bash` at the end is what left a container sitting around for days after the
# tests finished.
if [ "${NN_DEBUG:-0}" = "1" ]; then
    echo "NN_DEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$NN_GATE_RC"
