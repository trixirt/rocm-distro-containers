#!/bin/sh
# Shared runner for ALL the python-cupy-rocm test families (core, math,
# scipy-special, ...). A family's run.sh execs this with the CWD = the family
# directory, so that `docker build -t check .` picks up the family Dockerfile
# and ./output is the family's output dir.
#
# Steps:
#   1. Build the shared cupy-test-base image (../base/Dockerfile) ONLY if it is
#      missing or older than BASE_MAX_AGE_S (default 2 days) -- the heavy,
#      identical work (cupy install + test-tree staging + pytest plugins).
#   2. Build the thin family image (CWD/Dockerfile: FROM cupy-test-base).
#   3. Run it on a GPU, collect logs into ./output/, and exit with the gate rc.
#   4. Post-process test.log + results.xml (JUnit) into output/status.json --
#      the host-side, authoritative PASS/FAIL (the container rc is unreliable).
#
# Env overrides:
#   BASE_TAG        default cupy-test-base
#   BASE_MAX_AGE_S  default 2 days (172800 s)
#   FORCE_BASE=1    always rebuild the base
#   GPU             HIP_VISIBLE_DEVICES for the run (default 0 = dGPU)
set -e
# docker build ... | tee must propagate the build failure (tee's rc is 0,
# and a masked base-build failure once led to a STALE `check` image from the
# python-torch suite being run instead -- the results were torch's, not
# cupy's). pipefail makes the pipeline fail like the build does.
set -o pipefail

# --- help --------------------------------------------------------------------
case "${1:-}" in
  -h|--help)
    cat <<'HELP'
Usage: run.sh [-h|--help]

Runs one python-cupy-rocm test family inside a container (build base image if
stale, build thin family image, run on GPU, collect logs, write status.json).

Environment variables (all optional):

  FORCE_BASE=1          Always rebuild the shared cupy-test-base image
                        (use after a Fedora repo update, e.g. cupy 14.2 -> 14.3)
  BASE_TAG              Base image tag           (default: cupy-test-base)
  BASE_MAX_AGE_S        Max base-image age in s  (default: 172800 = 2 days)
  GPU                   HIP_VISIBLE_DEVICES for the run (default: 0)
  BASELINE_FORCE=1      Force re-stage of the host-side baseline (spec+tree)

Per-family test controls (prefix = family name uppercased, dashes ->
underscores, e.g. CORE, SCIPY_SPECIAL, JIT):
  <FAM>_BUDGET_S        Total wall-clock budget for the pytest run  (s, 3600)
  <FAM>_PERTEST_S       Per-test timeout                            (s, 120)
  <FAM>_SEED            Random seed for test ordering
  <FAM>_RERUN_BUDGET_S  Budget for the second-pass re-run of failures (s, 600)
  <FAM>_DEBUG=1         Drop into a bash shell on failure (interactive)

Examples:
  ./run.sh                          # normal run (reuse fresh base)
  FORCE_BASE=1 ./run.sh             # force base rebuild (new cupy from Fedora)
  SCIPY_SPECIAL_BUDGET_S=7200 ./run.sh
  GPU=1 ./run.sh                    # run on the second HIP device
  CORE_DEBUG=1 ./run.sh             # get a shell if core fails
HELP
    exit 0
    ;;
esac

base_ctx="$(cd "$(dirname "$0")" && pwd)"
fam=$(pwd)

BASE_TAG=${BASE_TAG:-cupy-test-base}
BASE_MAX_AGE_S=${BASE_MAX_AGE_S:-$((2 * 86400))}
GPU=${GPU:-0}

rm -rf output
mkdir output

# Report whether a test RPM is present in base/rpms/ (the Dockerfile installs
# it over the repo cupy if so). Informational only -- the install happens in
# the Dockerfile, and it only takes effect when the base image is (re)built,
# i.e. FORCE_BASE=1 or a stale/missing base.
# Glob loop, not `ls | head`: with set -e + pipefail an ls that matches
# nothing exits 2 and would kill the runner before it prints anything.
test_rpm=
for r in "$base_ctx"/rpms/*.rpm; do
    [ -f "$r" ] && { test_rpm=$r; break; }
done
if [ -n "$test_rpm" ]; then
    echo "TEST RPM found: $(basename "$test_rpm") -- will override repo cupy (FORCE_BASE=1 to rebuild)"
else
    echo "no test RPM in base/rpms/ -- using Rawhide repo cupy"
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

# 1b. Stage the host-side baseline (spec + tree + manifest) for the host-side
#     root-cause AI. Re-stage when we just (re)built the base so the reference
#     tracks the fresh image; on a reused base, skip unless missing.
echo "staging host-side baseline ($base_ctx/baseline/) [BASELINE_FORCE=$need]"
BASELINE_FORCE=$need bash "$base_ctx/stage-baseline.sh" 2>&1 | tee -a output/stage-baseline.log || \
    echo "warning: stage-baseline.sh failed (continuing -- the test can still run)"

# 2. Thin family image on top of the base.
# The tag is suite-specific (cupy-check, NOT check) on purpose: the
# python-torch suite on this host uses the plain `check` tag, and reusing it
# here once ran the stale torch image instead of cupy.
docker build -t cupy-check "$fam" 2>&1 | tee output/docker-build.log

# 3. Run on a GPU, collect logs, propagate the gate rc.
set +e
CID=$(docker run -e HIP_VISIBLE_DEVICES="$GPU" --device /dev/kfd --device /dev/dri -d cupy-check)
docker wait ${CID}
rc=$?
docker logs ${CID} > output/docker-run.log
docker cp ${CID}:/test.log output/ 2>/dev/null || true
docker cp ${CID}:/results.xml output/ 2>/dev/null || true
docker rm -f ${CID}

# 4. Host-side status.json writer (post-processes the copied-out files).
#    The container rc is unreliable, and test.sh may exit early (smoke fail)
#    without writing status.json. So we do it here, on the host, from the
#    test.log + results.xml that were just copied out.
fam_name=$(basename "$fam")
python3 - "output" "$fam_name" <<'PYEOF'
import json, os, re, sys
dir_ = sys.argv[1]
fam  = sys.argv[2]
log_p  = os.path.join(dir_, 'test.log')
xml_p  = os.path.join(dir_, 'results.xml')
out_p  = os.path.join(dir_, 'status.json')

# --- counts: prefer JUnit XML, fall back to the log summary line -------------
# Always bound from the start: an early smoke-fail exits before pytest writes
# results.xml, and the first version of this script crashed with a NameError
# (counts unbound) and dropped status.json entirely.
counts = {"passed": 0, "failed": 0, "error": 0, "skipped": 0}
src = "none"
try:
    import xml.etree.ElementTree as ET
    if os.path.exists(xml_p):
        root = ET.parse(xml_p).getroot()
        ts = root if root.tag == 'testsuite' else (root.find('testsuite') or root)
        def _i(k): return int(ts.get(k, 0) or 0)
        counts = {"passed": max(0, _i('tests') - _i('failures') - _i('errors') - _i('skipped')),
                  "failed": _i('failures'), "error": _i('errors'), "skipped": _i('skipped')}
        src = "junitxml"
except Exception:
    pass
if src == "none":
    src = "log"
    try:
        log = open(log_p).read()
        m = re.search(r'=\s*((?:\d+\s+\w+[ ,]*)*)in [0-9.]+s\s*=', log)
        if m:
            c = {w: int(n) for n, w in re.findall(r'(\d+)\s+(failed|passed|skipped|deselected|error)', m.group(1))}
            counts = {"passed": c.get("passed",0), "failed": c.get("failed",0),
                      "skipped": c.get("skipped",0), "error": c.get("error",0)}
    except Exception:
        pass

# --- gate decision: the GATE line wins, then smoke-fail, then the XML --------
gate = "FAIL"
try:
    log = open(log_p).read()
    if re.search(r'GATE:\s*PASS', log): gate = "PASS"
    elif re.search(r'GATE:\s*FAIL', log): gate = "FAIL"
    elif re.search(r'SMOKE FAILED|skipping the full', log): gate = "FAIL"
    elif src == "junitxml": gate = "PASS" if counts["failed"]==0 and counts["error"]==0 else "FAIL"
except Exception:
    pass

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
