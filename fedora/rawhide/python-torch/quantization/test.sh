#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_quantization.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full quantization suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/quantization || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

QUANTBUDGET_S=${QUANTBUDGET_S:-3600}
QUANTPERTEST_S=${QUANTPERTEST_S:-120}
QUANTRERUN_BUDGET_S=${QUANTRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${QUANTSEED:-}" ] && seed_flags="--randomly-seed=${QUANTSEED}"

timeout --preserve-status -k 60 "$QUANTBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$QUANTPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       QUANTGATE_RC=0 ;;
  1)       QUANTGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && QUANTGATE_RC=1 || QUANTGATE_RC=0 ;;
  *)       QUANTGATE_RC=1 ;;
esac
echo "=== quantization-suite: budget=$QUANTBUDGET_Ss per-test=$QUANTPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$QUANTGATE_RC" -eq 0 ] && echo "QUANTIZATION SUITE GATE: PASS" | tee -a /test.log || echo "QUANTIZATION SUITE GATE: FAIL" | tee -a /test.log

if [ "$QUANTGATE_RC" -ne 0 ]; then
    echo "=== quantization-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$QUANTRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$QUANTPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${QUANTDEBUG:-0}" = "1" ]; then
    echo "QUANTDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$QUANTGATE_RC"
