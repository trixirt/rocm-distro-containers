#!/bin/sh
# Host-side wrapper for the conch COPR GPU lane.
# Build the image (latest copr RPM installed at run time), run it with GPU passthrough, and collect everything into
# output/run-<timestamp>/ for out-of-band analysis.
#
# Differences from the rocblas check/run.sh template, deliberately:
#   - rc=$(docker wait) captures the CONTAINER exit code (docker wait's own
#     rc is always 0); run.sh exits with it, so CI/automation can gate.
#   - output/ is never wiped: each run gets its own timestamped dir, and
#     output/latest symlinks to the most recent one.
#   - host.env records which machine ran the lane (3-machine LAN, no
#     identity guard elsewhere) plus host GPU agents and docker version.
#   - no in-script AI analysis part; analysis happens out-of-band against
#     the collected output/.
#
# Usage:  sh run.sh        (on a machine with an AMD GPU)

LANE_DIR=$(cd "$(dirname "$0")" && pwd)
OUT=$LANE_DIR/output
RUNDIR=$OUT/run-$(date +%Y%m%d-%H%M%S)
mkdir -p "$RUNDIR"

# --- host environment (self-describing log) --------------------------------
{
  echo "date_utc: $(date -u '+%Y-%m-%d %H:%M:%S')"
  echo "hostname: $(hostname)"
  uname -a
  echo "docker: $(docker version --format '{{.Server.Version}}' 2>/dev/null || echo unknown)"
  echo "host GPU agents:"
  rocm_agent_enumerator 2>/dev/null || echo "  (rocm_agent_enumerator not available on host)"
} > "$RUNDIR/host.env"

# --- build ------------------------------------------------------------------
# No `| tee` here: a pipeline's exit status is tee's (always 0), which would
# mask a failed build and let the script sail into `docker run`.
echo "==> docker build (log: $RUNDIR/docker-build.log)"
docker build -t conch-copr-test "$LANE_DIR" > "$RUNDIR/docker-build.log" 2>&1
brc=$?
if [ "$brc" -ne 0 ]; then
  echo "RESULT: FAIL (docker build, rc=$brc)" > "$RUNDIR/result.txt"
  tail -25 "$RUNDIR/docker-build.log"
  exit "$brc"
fi

# --- run --------------------------------------------------------------------
echo "==> docker run with --device /dev/kfd --device /dev/dri"
CID=$(docker run -e HIP_VISIBLE_DEVICES=0 --device /dev/kfd --device /dev/dri -d conch-copr-test) \
  || { echo "RESULT: FAIL (docker run did not start)" > "$RUNDIR/result.txt"; exit 1; }
[ -n "$CID" ] || { echo "RESULT: FAIL (no container id)" > "$RUNDIR/result.txt"; exit 1; }

# The container exit code is what docker wait PRINTS, not its own rc.
rc=$(docker wait "$CID")

docker logs "$CID" > "$RUNDIR/docker-run.log" 2>&1
docker cp "$CID":/results "$RUNDIR/container-results" 2>/dev/null \
  || echo "WARN: could not docker cp /results from container"
docker rm -f "$CID" > /dev/null 2>&1

# --- verdict ----------------------------------------------------------------
{
  echo "run: $(basename "$RUNDIR")"
  echo "host: $(sed -n 's/^hostname: //p' "$RUNDIR/host.env")"
  echo "container_rc: $rc"
  if [ -f "$RUNDIR/container-results/summary.txt" ]; then
    cat "$RUNDIR/container-results/summary.txt"
  else
    # No summary.txt = build.sh died before the suites (gate/env/wheel stage);
    # fall back to the last pytest summary line, if any.
    pytest_summary=$(grep -E "^=+ .* =+$" "$RUNDIR/docker-run.log" | tail -1)
    echo "pytest: ${pytest_summary:-no pytest summary in docker-run.log}"
  fi
  if [ "$rc" -eq 0 ]; then echo "RESULT: PASS"; else echo "RESULT: FAIL"; fi
} > "$RUNDIR/result.txt"

ln -sfn "$(basename "$RUNDIR")" "$OUT/latest"
cat "$RUNDIR/result.txt"
exit "$rc"
