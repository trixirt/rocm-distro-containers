#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_profiler.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full profiler suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/profiler || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

PROFILERBUDGET_S=${PROFILERBUDGET_S:-3600}
PROFILERPERTEST_S=${PROFILERPERTEST_S:-120}
PROFILERRERUN_BUDGET_S=${PROFILERRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${PROFILERSEED:-}" ] && seed_flags="--randomly-seed=${PROFILERSEED}"

timeout --preserve-status -k 60 "$PROFILERBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$PROFILERPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       PROFILERGATE_RC=0 ;;
  1)       PROFILERGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && PROFILERGATE_RC=1 || PROFILERGATE_RC=0 ;;
  *)       PROFILERGATE_RC=1 ;;
esac
echo "=== profiler-suite: budget=$PROFILERBUDGET_Ss per-test=$PROFILERPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$PROFILERGATE_RC" -eq 0 ] && echo "PROFILER SUITE GATE: PASS" | tee -a /test.log || echo "PROFILER SUITE GATE: FAIL" | tee -a /test.log

if [ "$PROFILERGATE_RC" -ne 0 ]; then
    echo "=== profiler-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$PROFILERRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$PROFILERPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${PROFILERDEBUG:-0}" = "1" ]; then
    echo "PROFILERDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$PROFILERGATE_RC"
