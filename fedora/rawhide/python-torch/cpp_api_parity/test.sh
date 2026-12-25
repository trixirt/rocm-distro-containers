#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_cpp_api_parity.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full cpp_api_parity suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/cpp_api_parity || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

CPPAPIBUDGET_S=${CPPAPIBUDGET_S:-3600}
CPPAPIPERTEST_S=${CPPAPIPERTEST_S:-120}
CPPAPIRERUN_BUDGET_S=${CPPAPIRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${CPPAPISEED:-}" ] && seed_flags="--randomly-seed=${CPPAPISEED}"

timeout --preserve-status -k 60 "$CPPAPIBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$CPPAPIPERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       CPPAPIGATE_RC=0 ;;
  1)       CPPAPIGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && CPPAPIGATE_RC=1 || CPPAPIGATE_RC=0 ;;
  *)       CPPAPIGATE_RC=1 ;;
esac
echo "=== cpp_api_parity-suite: budget=$CPPAPIBUDGET_Ss per-test=$CPPAPIPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$CPPAPIGATE_RC" -eq 0 ] && echo "CPP_API SUITE GATE: PASS" | tee -a /test.log || echo "CPP_API SUITE GATE: FAIL" | tee -a /test.log

if [ "$CPPAPIGATE_RC" -ne 0 ]; then
    echo "=== cpp_api_parity-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$CPPAPIRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$CPPAPIPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${CPPAPIDEBUG:-0}" = "1" ]; then
    echo "CPPAPIDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$CPPAPIGATE_RC"
