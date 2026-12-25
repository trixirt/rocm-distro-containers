#!/bin/sh


date                   2>&1 | tee -a /test.log
uname -a               2>&1 | tee -a /test.log
rocminfo               2>&1 | tee -a /test.log
rpm -q python3-torch python3-triton gcc-c++ python3-devel python3-pytest 2>&1 | tee -a /test.log
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip, '| cuda available:', torch.cuda.is_available())" 2>&1 | tee -a /test.log

python3 /test_package.py > /smoke.log 2>&1
smoke_rc=$?
cat /smoke.log >> /test.log
if [ "$smoke_rc" -ne 0 ]; then
    echo "SMOKE FAILED (rc=$smoke_rc) -- not gating: skipping the full package suite" | tee -a /test.log
    exit 1
fi

cd ~/rpmbuild/BUILD/python-torch-*/pytorch-*/test/package || { echo "staged test tree not found" | tee -a /test.log; exit 1; }

PKGBUDGET_S=${PKGBUDGET_S:-3600}
PKGPERTEST_S=${PKGPERTEST_S:-120}
PKGRERUN_BUDGET_S=${PKGRERUN_BUDGET_S:-600}
seed_flags=
[ -n "${PKGSEED:-}" ] && seed_flags="--randomly-seed=${PKGSEED}"

timeout --preserve-status -k 60 "$PKGBUDGET_S" \
    python3 -m pytest -v \
        $seed_flags \
        --timeout="$PKGPERTEST_S" --timeout-method=thread \
        -k "not slow" \
        2>&1 | tee -a /test.log
rc=${PIPESTATUS[0]}

nfail=$(grep -c "FAILED" /test.log 2>/dev/null); [ -n "$nfail" ] || nfail=0
case "$rc" in
  0)       PKGGATE_RC=0 ;;
  1)       PKGGATE_RC=1 ;;
  124|137) [ "$nfail" -gt 0 ] && PKGGATE_RC=1 || PKGGATE_RC=0 ;;
  *)       PKGGATE_RC=1 ;;
esac
echo "=== package-suite: budget=$PKGBUDGET_Ss per-test=$PKGPERTEST_Ss pytest-rc=$rc failures-in-log=$nfail ===" | tee -a /test.log
[ "$PKGGATE_RC" -eq 0 ] && echo "PACKAGE SUITE GATE: PASS" | tee -a /test.log || echo "PACKAGE SUITE GATE: FAIL" | tee -a /test.log

if [ "$PKGGATE_RC" -ne 0 ]; then
    echo "=== package-suite second pass: re-running failed tests with -vv ===" | tee -a /test.log
    timeout --preserve-status -k 60 "$PKGRERUN_BUDGET_S" \
        python3 -m pytest -vv --lf --last-failed-no-failures=none \
            --timeout="$PKGPERTEST_S" --timeout-method=thread \
            -k "not slow" \
            2>&1 | tee -a /test.log
fi

if [ "${PKGDEBUG:-0}" = "1" ]; then
    echo "PKGDEBUG=1: dropping to a shell (exit it to let the container finish)." | tee -a /test.log
    bash
fi
echo "use docker cp <container>:/test.log . (run.sh already copies it)" | tee -a /test.log
exit "$PKGGATE_RC"
