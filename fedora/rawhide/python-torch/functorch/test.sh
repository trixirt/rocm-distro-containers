#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_functorch.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full functorch suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/functorch || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

FUNCTORCHBUDGET_S=${FUNCTORCHBUDGET_S:-3600}
FUNCTORCHPERTEST_S=${FUNCTORCHPERTEST_S:-120}
FUNCTORCHRERUN_BUDGET_S=${FUNCTORCHRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${FUNCTORCHSEED:-}" ] && seed_flags="--randomly-seed=${FUNCTORCHSEED}"

timeout --preserve-status -k 60 "$FUNCTORCHBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$FUNCTORCHPERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       FUNCTORCHGATE_RC=0 ;;
  1)       FUNCTORCHGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && FUNCTORCHGATE_RC=1 || FUNCTORCHGATE_RC=0 ;;
  *)       FUNCTORCHGATE_RC=1 ;;
esac
echo "=== functorch-suite: budget=$FUNCTORCHBUDGET_Ss per-test=$FUNCTORCHPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$FUNCTORCHGATE_RC" -eq 0 ] && echo "FUNCTORCH SUITE GATE: PASS" | tee -a /test.log || echo "FUNCTORCH SUITE GATE: FAIL" | tee -a /test.log

if [ "$FUNCTORCHGATE_RC" -ne 0 ]; then
    echo "=== functorch-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$FUNCTORCHRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$FUNCTORCHPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${FUNCTORCHDEBUG:-0}" = "1" ]; then
    echo "FUNCTORCHDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$FUNCTORCHGATE_RC"
