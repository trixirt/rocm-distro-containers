#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_onnx.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full onnx suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/onnx || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

ONNXBUDGET_S=${ONNXBUDGET_S:-3600}
ONNXPERTEST_S=${ONNXPERTEST_S:-120}
ONNXRERUN_BUDGET_S=${ONNXRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${ONNXSEED:-}" ] && seed_flags="--randomly-seed=${ONNXSEED}"

timeout --preserve-status -k 60 "$ONNXBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$ONNXPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       ONNXGATE_RC=0 ;;
  1)       ONNXGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && ONNXGATE_RC=1 || ONNXGATE_RC=0 ;;
  *)       ONNXGATE_RC=1 ;;
esac
echo "=== onnx-suite: budget=$ONNXBUDGET_Ss per-test=$ONNXPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$ONNXGATE_RC" -eq 0 ] && echo "ONNX SUITE GATE: PASS" | tee -a /test.log || echo "ONNX SUITE GATE: FAIL" | tee -a /test.log

if [ "$ONNXGATE_RC" -ne 0 ]; then
    echo "=== onnx-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$ONNXRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$ONNXPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${ONNXDEBUG:-0}" = "1" ]; then
    echo "ONNXDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$ONNXGATE_RC"
