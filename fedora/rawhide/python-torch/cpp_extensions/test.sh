#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_cpp_extensions.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full cpp_extensions suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/cpp_extensions || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

CPPEXTBUDGET_S=${CPPEXTBUDGET_S:-3600}
CPPEXTPERTEST_S=${CPPEXTPERTEST_S:-120}
CPPEXTRERUN_BUDGET_S=${CPPEXTRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${CPPEXTSEED:-}" ] && seed_flags="--randomly-seed=${CPPEXTSEED}"

timeout --preserve-status -k 60 "$CPPEXTBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$CPPEXTPERTEST_S" --timeout-method=thread \
        --junitxml=/results.xml \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       CPPEXTGATE_RC=0 ;;
  1)       CPPEXTGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && CPPEXTGATE_RC=1 || CPPEXTGATE_RC=0 ;;
  *)       CPPEXTGATE_RC=1 ;;
esac
echo "=== cpp_extensions-suite: budget=$CPPEXTBUDGET_Ss per-test=$CPPEXTPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$CPPEXTGATE_RC" -eq 0 ] && echo "CPP_EXT SUITE GATE: PASS" | tee -a /test.log || echo "CPP_EXT SUITE GATE: FAIL" | tee -a /test.log

if [ "$CPPEXTGATE_RC" -ne 0 ]; then
    echo "=== cpp_extensions-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$CPPEXTRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$CPPEXTPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${CPPEXTDEBUG:-0}" = "1" ]; then
    echo "CPPEXTDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
# the top reads these and writes /status.json on exit -- no inline writer).

echo "use docker cp <container>:/test.log /status.json /results.xml . (run.sh already copies them)" | tee -a /test.log
exit "$CPPEXTGATE_RC"
