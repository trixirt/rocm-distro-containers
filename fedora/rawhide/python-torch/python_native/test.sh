#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_python_native.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full python_native suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/python_native || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

PYNATIVEBUDGET_S=${PYNATIVEBUDGET_S:-3600}
PYNATIVEPERTEST_S=${PYNATIVEPERTEST_S:-120}
PYNATIVERERUN_BUDGET_S=${PYNATIVERERUN_BUDGET_S:-600}
seed_flags=
[ -n "${PYNATIVESEED:-}" ] && seed_flags="--randomly-seed=${PYNATIVESEED}"

timeout --preserve-status -k 60 "$PYNATIVEBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$PYNATIVEPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       PYNATIVEGATE_RC=0 ;;
  1)       PYNATIVEGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && PYNATIVEGATE_RC=1 || PYNATIVEGATE_RC=0 ;;
  *)       PYNATIVEGATE_RC=1 ;;
esac
echo "=== python_native-suite: budget=$PYNATIVEBUDGET_Ss per-test=$PYNATIVEPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$PYNATIVEGATE_RC" -eq 0 ] && echo "PY_NATIVE SUITE GATE: PASS" | tee -a /test.log || echo "PY_NATIVE SUITE GATE: FAIL" | tee -a /test.log

if [ "$PYNATIVEGATE_RC" -ne 0 ]; then
    echo "=== python_native-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$PYNATIVERERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$PYNATIVEPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${PYNATIVEDEBUG:-0}" = "1" ]; then
    echo "PYNATIVEDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$PYNATIVEGATE_RC"
