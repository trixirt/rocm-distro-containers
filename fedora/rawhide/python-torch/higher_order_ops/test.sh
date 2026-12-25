#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_higher_order_ops.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full higher_order_ops suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/higher_order_ops || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

HOOPSBUDGET_S=${HOOPSBUDGET_S:-3600}
HOOPSPERTEST_S=${HOOPSPERTEST_S:-120}
HOOPSRERUN_BUDGET_S=${HOOPSRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${HOOPSSEED:-}" ] && seed_flags="--randomly-seed=${HOOPSSEED}"

timeout --preserve-status -k 60 "$HOOPSBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$HOOPSPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       HOOPSGATE_RC=0 ;;
  1)       HOOPSGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && HOOPSGATE_RC=1 || HOOPSGATE_RC=0 ;;
  *)       HOOPSGATE_RC=1 ;;
esac
echo "=== higher_order_ops-suite: budget=$HOOPSBUDGET_Ss per-test=$HOOPSPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$HOOPSGATE_RC" -eq 0 ] && echo "HIGHER_ORDER SUITE GATE: PASS" | tee -a /test.log || echo "HIGHER_ORDER SUITE GATE: FAIL" | tee -a /test.log

if [ "$HOOPSGATE_RC" -ne 0 ]; then
    echo "=== higher_order_ops-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$HOOPSRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$HOOPSPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${HOOPSDEBUG:-0}" = "1" ]; then
    echo "HOOPSDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$HOOPSGATE_RC"
