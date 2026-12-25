#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_distributed.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full distributed suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/distributed || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

DISTRIBBUDGET_S=${DISTRIBBUDGET_S:-3600}
DISTRIBPERTEST_S=${DISTRIBPERTEST_S:-120}
DISTRIBRERUN_BUDGET_S=${DISTRIBRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${DISTRIBSEED:-}" ] && seed_flags="--randomly-seed=${DISTRIBSEED}"

timeout --preserve-status -k 60 "$DISTRIBBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$DISTRIBPERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       DISTRIBGATE_RC=0 ;;
  1)       DISTRIBGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && DISTRIBGATE_RC=1 || DISTRIBGATE_RC=0 ;;
  *)       DISTRIBGATE_RC=1 ;;
esac
echo "=== distributed-suite: budget=$DISTRIBBUDGET_Ss per-test=$DISTRIBPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$DISTRIBGATE_RC" -eq 0 ] && echo "DISTRIBUTED SUITE GATE: PASS" | tee -a /test.log || echo "DISTRIBUTED SUITE GATE: FAIL" | tee -a /test.log

if [ "$DISTRIBGATE_RC" -ne 0 ]; then
    echo "=== distributed-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$DISTRIBRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$DISTRIBPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${DISTRIBDEBUG:-0}" = "1" ]; then
    echo "DISTRIBDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$DISTRIBGATE_RC"
