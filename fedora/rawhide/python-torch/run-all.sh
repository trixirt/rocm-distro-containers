#!/bin/sh
# run-all.sh — run the python-torch test families sequentially on one GPU.
#
# Each family dir has a run.sh that execs ../base/run-family.sh (build the
# shared base image if stale, stage the host-side baseline, build the thin
# family image, run it on a GPU, gate on the result). This walks the family
# dirs in order, records pass/fail + duration, and prints a summary. It does
# NOT stop at the first failure -- the point is the whole picture.
#
# Usage:
#   ./run-all.sh                            # run every family
#   FAMILIES="nn optim autograd" ./run-all.sh
#   SKIP="mobile check" ./run-all.sh
#   LIST=1 ./run-all.sh                     # just print the family list
#
# Env overrides:
#   FAMILIES   space-separated subset (default: every dir with a run.sh)
#   SKIP       space-separated families to drop
#   OUT_DIR    results dir (default: ./run-all)
#   LIST=1     only print the family list, don't run
#   (BASE_MAX_AGE_S, FORCE_BASE, BASE_TAG, <FAM>_BUDGET_S, SEED, ... pass
#    straight through to run-family.sh / the families)
#
# Exit: 0 if every family that ran passed, 1 if any failed (or none ran).
set -u
ROOT=$(cd "$(dirname "$0")" && pwd)
OUT_DIR=${OUT_DIR:-$ROOT/run-all}
TSV="$OUT_DIR/results.tsv"
LOG="$OUT_DIR/run-all.log"

# --- enumerate families (every top-level dir with a run.sh, except base/) ----
fams=""
for d in "$ROOT"/*/; do
    b=$(basename "$d")
    [ "$b" = base ] && continue
    [ -f "$d/run.sh" ] || continue
    fams="$fams $b"
done

# --- optional subset / skip --------------------------------------------------
[ -n "${FAMILIES:-}" ] && fams="$FAMILIES"
if [ -n "${SKIP:-}" ]; then
    out=""
    for f in $fams; do
        skip=0
        for s in $SKIP; do [ "$f" = "$s" ] && skip=1; done
        [ "$skip" = 1 ] && continue
        out="$out $f"
    done
    fams="$out"
fi

if [ -n "${LIST:-}" ]; then
    for f in $fams; do printf '%s\n' "$f"; done
    exit 0
fi

mkdir -p "$OUT_DIR"

# --- run each family sequentially, record the gate rc + duration -------------
echo -e "family\tresult\trc\tsecs\tstarted_utc" > "$TSV"
total=0; passed=0; failed=0; skipped=0
for f in $fams; do
    dir="$ROOT/$f"
    if [ ! -f "$dir/run.sh" ]; then
        printf '[run-all] %s: no run.sh -- skipping\n' "$f" | tee -a "$LOG"
        printf '%s\tSKIP\t-\t-\t%s\n' "$f" "$(date -u +%FT%TZ)" >> "$TSV"
        skipped=$((skipped+1))
        continue
    fi
    total=$((total+1))
    start=$(date +%s)
    {
        echo "================================================================"
        echo "[run-all] family: $f   $(date -u '+%FT%TZ')"
        echo "================================================================"
    } | tee -a "$LOG"
    ( cd "$dir" && ./run.sh ) >>"$LOG" 2>&1
    rc=$?
    secs=$(( $(date +%s) - start ))
    # Prefer the family's status.json (real pytest counts) over the container rc,
    # which is unreliable (the gate can say FAIL yet the container still exit 0).
    sj="$dir/output/status.json"
    if [ -f "$sj" ]; then
        # FAIL if the status says FAIL, or there are any failures/errors (a
        # collection *error* leaves `failed` at 0, so `failed==0` alone is not
        # a pass signal -- key off status + both failure counters).
        res=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print('FAIL' if (d.get('status')=='FAIL' or d.get('failed',0)>0 or d.get('error',0)>0) else 'PASS')" "$sj" 2>/dev/null)
        [ -n "$res" ] || res=FAIL
    else
        [ "$rc" -eq 0 ] && res=PASS || res=FAIL
    fi
    if [ "$res" = "PASS" ]; then passed=$((passed+1)); else failed=$((failed+1)); fi
    printf '[run-all] %-18s %s  (rc=%d, %ds)\n' "$f" "$res" "$rc" "$secs" | tee -a "$LOG"
    printf '%s\t%s\t%d\t%d\t%s\n' "$f" "$res" "$rc" "$secs" "$(date -u +%FT%TZ)" >> "$TSV"
done

# --- summary -----------------------------------------------------------------
echo
echo "==================== RUN-ALL SUMMARY ===================="
awk -F'\t' 'NR>1{printf "  %-18s %s  (rc=%s, %ss)\n", $1, $2, $3, $4}' "$TSV"
echo "---------------------------------------------------------"
printf '  total=%d  passed=%d  failed=%d  skipped=%d\n' "$total" "$passed" "$failed" "$skipped"
echo "  results.tsv : $TSV"
echo "  run-all.log : $LOG"
echo "========================================================="

[ "$total" -gt 0 ] && [ "$failed" -eq 0 ]
