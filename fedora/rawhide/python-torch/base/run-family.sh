#!/bin/sh
# Shared runner for ALL the python-torch test families (nn, autograd, ao, ...).
# A family's run.sh execs this with the CWD = the family directory, so that
# `docker build -t check .` picks up the family Dockerfile and ./output is the
# family's output dir.
#
# Steps:
#   1. Build the shared torch-test-base image (../base/Dockerfile) ONLY if it is
#      missing or older than BASE_MAX_AGE_S (default 2 days) -- the heavy,
#      identical work (torch install + source staging + pytest plugins).
#   2. Build the thin family image (CWD/Dockerfile: FROM torch-test-base).
#   3. Run it on a GPU, collect logs into ./output/, and exit with the gate rc.
#
# Env overrides:
#   BASE_TAG        default torch-test-base
#   BASE_MAX_AGE_S  default 2 days (172800 s)
#   FORCE_BASE=1    always rebuild the base
set -e

# --- help --------------------------------------------------------------------
case "${1:-}" in
  -h|--help)
    cat <<'HELP'
Usage: run.sh [-h|--help]

Runs one python-torch test family inside a container (build base image if
stale, build thin family image, run on GPU, collect logs, write status.json).

Environment variables (all optional):

  FORCE_BASE=1          Always rebuild the shared torch-test-base image
                        (use after a Fedora repo update, e.g. torch 2.14 -> 2.15)
  BASE_TAG              Base image tag           (default: torch-test-base)
  BASE_MAX_AGE_S        Max base-image age in s  (default: 172800 = 2 days)
  BASELINE_FORCE=1      Force re-stage of the host-side baseline (spec+tree)

Per-family test controls (prefix = family name uppercased, e.g. NN, AO, JIT):
  <FAM>_BUDGET_S        Total wall-clock budget for the pytest run  (s)
  <FAM>_PERTEST_S       Per-test timeout                            (s)
  <FAM>_SEED            Random seed for test ordering
  <FAM>_RERUN_BUDGET_S  Budget for the second-pass re-run of failures (s)
  <FAM>_DEBUG=1         Drop into a bash shell on failure (interactive)

Examples:
  ./run.sh                          # normal run (reuse fresh base)
  FORCE_BASE=1 ./run.sh             # force base rebuild (new torch from Fedora)
  NN_BUDGET_S=7200 ./run.sh         # give nn 2 h instead of 1 h
  NN_DEBUG=1 ./run.sh               # get a shell if nn fails
HELP
    exit 0
    ;;
esac

base_ctx="$(cd "$(dirname "$0")" && pwd)"
fam=$(pwd)
base_dockerfile="$base_ctx/Dockerfile"

BASE_TAG=${BASE_TAG:-torch-test-base}
BASE_MAX_AGE_S=${BASE_MAX_AGE_S:-$((2 * 86400))}

rm -rf output
mkdir output

# Report whether a test RPM is present in base/rpms/ (the Dockerfile installs
# it over the repo torch if so). This is just an informational check -- the
# actual install happens in the Dockerfile. Note: it only takes effect when
# the base image is (re)built, i.e. FORCE_BASE=1 or a stale/missing base.
test_rpm=$(ls "$base_ctx"/rpms/*.rpm 2>/dev/null | head -1)
if [ -n "$test_rpm" ]; then
    echo "TEST RPM found: $(basename "$test_rpm") -- will override repo torch (FORCE_BASE=1 to rebuild)"
else
    echo "no test RPM in base/rpms/ -- using Rawhide repo torch"
fi

# 1. Shared base image: build only if missing, stale, or forced.
now=$(date +%s)
need=1
if docker image inspect "$BASE_TAG" >/dev/null 2>&1; then
    created=$(docker image inspect --format '{{.Created}}' "$BASE_TAG")
    epoch=$(date -d "$created" +%s 2>/dev/null || echo 0)
    if [ "${epoch:-0}" -gt 0 ]; then
        age=$((now - epoch))
        if [ "$age" -lt "$BASE_MAX_AGE_S" ]; then
            need=0
            echo "base $BASE_TAG fresh ($((age/3600))h old) -- reusing"
        else
            echo "base $BASE_TAG stale ($((age/86400))d old) -- rebuilding"
        fi
    fi
fi
if [ "${FORCE_BASE:-0}" = "1" ]; then
    need=1
    echo "FORCE_BASE=1 -- rebuilding base"
fi
if [ "$need" -eq 1 ]; then
    echo "building base image $BASE_TAG (context: $base_ctx)"
    if [ "${FORCE_BASE:-0}" = "1" ]; then
        docker build --no-cache -t "$BASE_TAG" "$base_ctx" 2>&1 | tee output/base-build.log
    else
        docker build -t "$BASE_TAG" "$base_ctx" 2>&1 | tee output/base-build.log
    fi
fi

# 1b. Stage the host-side baseline (spec + patches + tree + manifest) for the
#     host-side root-cause AI. Re-stage when we just (re)built the base so the
#     reference tracks the fresh image; on a reused base, skip unless missing.
echo "staging host-side baseline ($base_ctx/baseline/) [BASELINE_FORCE=$need]"
BASELINE_FORCE=$need bash "$base_ctx/stage-baseline.sh" 2>&1 | tee -a output/stage-baseline.log || \
    echo "warning: stage-baseline.sh failed (continuing -- the test can still run)"

# 2. Thin family image on top of the base.
docker build -t check "$fam" 2>&1 | tee output/docker-build.log

# 3. Run on a GPU, collect logs, propagate the gate rc.
set +e
CID=$(docker run -e HIP_VISIBLE_DEVICES=0 --device /dev/kfd --device /dev/dri -d check)
docker wait ${CID}
rc=$?
docker logs ${CID} > output/docker-run.log
docker cp ${CID}:/test.log output/ 2>/dev/null || true
docker cp ${CID}:/results.xml output/ 2>/dev/null || true
docker rm -f ${CID}

# 4. Host-side status.json writer (post-processes the copied-out files).
#    The container rc is unreliable, and the test.sh may exit early (smoke
#    fail) without writing status.json. So we do it here, on the host, from
#    the test.log + results.xml that were just copied out.
fam_name=$(basename "$fam")
python3 - "output" "$fam_name" <<'PYEOF'
import json, os, re, sys
dir_ = sys.argv[1]
fam  = sys.argv[2]
log_p  = os.path.join(dir_, 'test.log')
xml_p  = os.path.join(dir_, 'results.xml')
out_p  = os.path.join(dir_, 'status.json')

# --- counts: prefer JUnit XML, fall back to log scrape -----------------------
src = "junitxml"
try:
    import xml.etree.ElementTree as ET
    if os.path.exists(xml_p):
        root = ET.parse(xml_p).getroot()
        ts = root if root.tag == 'testsuite' else (root.find('testsuite') or root)
        def _i(k): return int(ts.get(k, 0) or 0)
        counts = {"passed": max(0, _i('tests') - _i('failures') - _i('errors') - _i('skipped')),
                  "failed": _i('failures'), "error": _i('errors'), "skipped": _i('skipped')}
except Exception:
    src = "log"
    counts = {"passed":0,"failed":0,"error":0,"skipped":0}
    try:
        log = open(log_p).read()
        m = re.search(r'=\s*((?:\d+\s+\w+[ ,]*)*)in [0-9.]+s\s*=', log)
        if m:
            c = {w: int(n) for n, w in re.findall(r'(\d+)\s+(failed|passed|skipped|deselected|error)', m.group(1))}
            counts["passed"] = c.get("passed",0); counts["failed"] = c.get("failed",0)
            counts["skipped"] = c.get("skipped",0); counts["error"] = c.get("error",0)
    except Exception: pass

# --- gate decision: grep the test.log for the GATE line -----------------------
gate = "FAIL"
try:
    log = open(log_p).read()
    if re.search(r'GATE:\s*PASS', log): gate = "PASS"
    elif re.search(r'GATE:\s*FAIL', log): gate = "FAIL"
    elif re.search(r'SMOKE FAILED|skipping the full', log): gate = "FAIL"
    elif os.path.exists(xml_p): gate = "PASS" if counts["failed"]==0 and counts["error"]==0 else "FAIL"
except Exception: pass

out = {
    "family":     fam,
    "status":     gate,
    "passed":     counts.get("passed",0),
    "failed":     counts.get("failed",0),
    "skipped":    counts.get("skipped",0),
    "error":      counts.get("error",0),
    "source":     src,
    "junitxml":   os.path.exists(xml_p),
    "timestamp":  __import__('datetime').datetime.utcnow().strftime('%FT%TZ'),
}
with open(out_p,'w') as f: json.dump(out, f, indent=2)
print("status.json:", json.dumps(out))
PYEOF

exit $rc
