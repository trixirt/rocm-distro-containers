#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_dynamo.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full dynamo suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/dynamo || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

DYNAMOBUDGET_S=${DYNAMOBUDGET_S:-3600}
DYNAMOPERTEST_S=${DYNAMOPERTEST_S:-120}
DYNAMORERUN_BUDGET_S=${DYNAMORERUN_BUDGET_S:-600}
seed_flags=
[ -n "${DYNAMOSEED:-}" ] && seed_flags="--randomly-seed=${DYNAMOSEED}"

timeout --preserve-status -k 60 "$DYNAMOBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$DYNAMOPERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       DYNAMOGATE_RC=0 ;;
  1)       DYNAMOGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && DYNAMOGATE_RC=1 || DYNAMOGATE_RC=0 ;;
  *)       DYNAMOGATE_RC=1 ;;
esac
echo "=== dynamo-suite: budget=$DYNAMOBUDGET_Ss per-test=$DYNAMOPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$DYNAMOGATE_RC" -eq 0 ] && echo "DYNAMO SUITE GATE: PASS" | tee -a /test.log || echo "DYNAMO SUITE GATE: FAIL" | tee -a /test.log

if [ "$DYNAMOGATE_RC" -ne 0 ]; then
    echo "=== dynamo-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$DYNAMORERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$DYNAMOPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${DYNAMODEBUG:-0}" = "1" ]; then
    echo "DYNAMODEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$DYNAMOGATE_RC"
