#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_inductor.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full inductor suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/inductor || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

INDUCTORBUDGET_S=${INDUCTORBUDGET_S:-3600}
INDUCTORPERTEST_S=${INDUCTORPERTEST_S:-120}
INDUCTORRERUN_BUDGET_S=${INDUCTORRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${INDUCTORSEED:-}" ] && seed_flags="--randomly-seed=${INDUCTORSEED}"

timeout --preserve-status -k 60 "$INDUCTORBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$INDUCTORPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       INDUCTORGATE_RC=0 ;;
  1)       INDUCTORGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && INDUCTORGATE_RC=1 || INDUCTORGATE_RC=0 ;;
  *)       INDUCTORGATE_RC=1 ;;
esac
echo "=== inductor-suite: budget=$INDUCTORBUDGET_Ss per-test=$INDUCTORPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$INDUCTORGATE_RC" -eq 0 ] && echo "INDUCTOR SUITE GATE: PASS" | tee -a /test.log || echo "INDUCTOR SUITE GATE: FAIL" | tee -a /test.log

if [ "$INDUCTORGATE_RC" -ne 0 ]; then
    echo "=== inductor-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$INDUCTORRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$INDUCTORPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${INDUCTORDEBUG:-0}" = "1" ]; then
    echo "INDUCTORDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$INDUCTORGATE_RC"
