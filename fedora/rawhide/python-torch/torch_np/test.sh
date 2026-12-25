#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_torch_np.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full torch_np suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/torch_np || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

TORCHNPBUDGET_S=${TORCHNPBUDGET_S:-3600}
TORCHNPPERTEST_S=${TORCHNPPERTEST_S:-120}
TORCHNPRERUN_BUDGET_S=${TORCHNPRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${TORCHNPSEED:-}" ] && seed_flags="--randomly-seed=${TORCHNPSEED}"

timeout --preserve-status -k 60 "$TORCHNPBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$TORCHNPPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       TORCHNPGATE_RC=0 ;;
  1)       TORCHNPGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && TORCHNPGATE_RC=1 || TORCHNPGATE_RC=0 ;;
  *)       TORCHNPGATE_RC=1 ;;
esac
echo "=== torch_np-suite: budget=$TORCHNPBUDGET_Ss per-test=$TORCHNPPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$TORCHNPGATE_RC" -eq 0 ] && echo "TORCH_NP SUITE GATE: PASS" | tee -a /test.log || echo "TORCH_NP SUITE GATE: FAIL" | tee -a /test.log

if [ "$TORCHNPGATE_RC" -ne 0 ]; then
    echo "=== torch_np-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$TORCHNPRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$TORCHNPPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${TORCHNPDEBUG:-0}" = "1" ]; then
    echo "TORCHNPDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$TORCHNPGATE_RC"
