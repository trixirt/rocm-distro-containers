#!/bin/sh
# stage-baseline.sh — stage the reference a failing test is compared against.
#
# Runs ON THE HOST (called from run-family.sh after the base build). The spec
# and SRPM always come from the FEDORA PROJECT (fedpkg clone + fedpkg srpm) --
# never from a local work area (e.g. /sfs/rocm/mocking/...), which is a
# scratch copy that may be stale, in-flight, or absent on this host. The
# upstream test tree is extracted from the Fedora SRPM's own Source0 tarball,
# so the reference is exactly what Rawhide builds.
#
# Idempotent: no-op if manifest.json exists AND not forced (BASELINE_FORCE !=
# 1). run-family.sh sets BASELINE_FORCE=1 when it (re)built the base image, so
# the reference re-stages to track the fresh base; on a reused base it's
# skipped.
#
# Stages to:
#   $BASELINE_DIR/fedora-cupy-rocm/   the fedpkg clone (spec + patches) + SRPM
#                                     + Source tarballs (fedpkg srpm)
#   $BASELINE_DIR/upstream-cupy/      the Source0 tree (cupy-<ver>/, tests
#                                     included) extracted from that tarball
#   $BASELINE_DIR/manifest.json       the map the root-cause prompt reads first
#
# Env overrides:
#   BASELINE_DIR    default $SCRIPT_DIR/baseline   (base/baseline/)
#   BASE_TAG        default cupy-test-base         (the base image, for the
#                                                         installed version)
#   BASELINE_FORCE  1 = re-stage even if manifest exists (set when base rebuilt)

set -u
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
BASELINE_DIR=${BASELINE_DIR:-$SCRIPT_DIR/baseline}
BASE_TAG=${BASE_TAG:-cupy-test-base}
BASELINE_FORCE=${BASELINE_FORCE:-0}

log() { printf '[stage-baseline] %s\n' "$*"; }

if [ -f "$BASELINE_DIR/manifest.json" ] && [ "$BASELINE_FORCE" != "1" ]; then
    log "already staged: $BASELINE_DIR (skipping; BASELINE_FORCE=$BASELINE_FORCE)"
    exit 0
fi

# --- extract + reorganize ----------------------------------------------------
# Idempotent: update the clone if it exists (else clone), and re-extract a
# fresh tree each time (so a version change never leaves two trees around).
mkdir -p "$BASELINE_DIR/fedora-cupy-rocm" "$BASELINE_DIR/upstream-cupy"
pushd "$BASELINE_DIR" >/dev/null
cd fedora-cupy-rocm
if [ -d python-cupy-rocm/.git ]; then
    log "python-cupy-rocm already cloned -- git fetch + reset to origin"
    ( cd python-cupy-rocm && BR=$(git rev-parse --abbrev-ref HEAD) \
        && git fetch --prune origin "$BR" && git reset --hard "origin/$BR" ) || \
    log "WARNING: git update failed (continuing with existing clone)"
else
    retry -d 1200 -j 600 -t 100 fedpkg clone --anonymous python-cupy-rocm
fi
cd python-cupy-rocm
retry -d 1200 -j 600 -t 100 fedpkg srpm
cd ..
cd ..
rm -rf "$BASELINE_DIR/upstream-cupy"/* 2>/dev/null || true
cd upstream-cupy
# prefer the tarball matching the spec's Version (stale Source tarballs from
# an older 'fedpkg srpm' are untracked and survive 'git reset --hard')
SPEC_V=$(sed -n 's/^Version:[[:space:]]*//p' ../fedora-cupy-rocm/python-cupy-rocm/python-cupy-rocm.spec | head -1)
tar xf "../fedora-cupy-rocm/python-cupy-rocm/cupy-$SPEC_V.tar.gz" 2>/dev/null || \
    tar xf ../fedora-cupy-rocm/python-cupy-rocm/cupy-*.tar.gz
cd ..
popd >/dev/null

log "fedora-cupy-rocm/: $(ls "$BASELINE_DIR/fedora-cupy-rocm/python-cupy-rocm" 2>/dev/null | tr '\n' ' ')"
if ls "$BASELINE_DIR/upstream-cupy"/cupy-*/tests >/dev/null 2>&1; then
    log "test tree: $(find "$BASELINE_DIR"/upstream-cupy/cupy-*/tests -name '*.py' | wc -l) .py files"
else
    log "WARNING: no test tree staged (the SRPM's Source tarball has no tests/)"
fi

# --- write the manifest ------------------------------------------------------
python3 - "$BASELINE_DIR" "$BASE_TAG" <<'PY'
import json, os, re, glob, subprocess, sys
baseline, base_tag = sys.argv[1], sys.argv[2]
def q(c, t=120):
    try:
        r = subprocess.run(c, capture_output=True, text=True, timeout=t)
        return r.stdout.strip().splitlines()[0]
    except Exception:
        return ""
# the host may not have cupy -- resolve the real tested version from the image
cupy_ver = q(["docker", "run", "--rm", "--entrypoint", "sh", base_tag,
              "-c", "python3 -c 'import cupy; print(cupy.__version__)'"])
spec = os.path.join(baseline, "fedora-cupy-rocm", "python-cupy-rocm",
                    "python-cupy-rocm.spec")
ver = rel = src0 = ""; patches = []
if os.path.exists(spec):
    t = open(spec).read()
    m = re.search(r'^Version:\s*(\S+)', t, re.M);  ver  = m.group(1) if m else ""
    m = re.search(r'^Release:\s*(\S+)', t, re.M);  rel  = m.group(1) if m else ""
    m = re.search(r'^Source0:\s*(\S+)', t, re.M);  src0 = m.group(1) if m else ""
    patches = re.findall(r'^(Patch\d*):\s*(\S+)', t, re.M)
hits = glob.glob(os.path.join(baseline, "fedora-cupy-rocm", "python-cupy-rocm",
                              "python-cupy-rocm*.src.rpm"))
srpm = hits[0] if hits else ""
if srpm:
    vr = q(["rpm", "-qp", "--qf", "%{VERSION} %{RELEASE}", srpm]).split()
    if len(vr) >= 1 and vr[0]: ver = vr[0]
    if len(vr) >= 2 and vr[1]: rel = vr[1]
# if the spec version is still a macro (SRPM not staged), fall back to the image
if (not ver) or ver.startswith("%"):
    mm = re.match(r'(\d+\.\d+\.\d+)', cupy_ver or "")
    if mm: ver = mm.group(1)
manifest = {
    "cupy_version":    cupy_ver,
    "fedora_spec":     {"version": ver, "release": rel, "source0": src0,
                        "srpm": os.path.basename(srpm) if srpm else None,
                        "patches": [{"id": p, "name": n} for p, n in patches]},
    "locations": {
        "baseline_dir":     baseline,
        "fedora_cupy":      os.path.join(baseline, "fedora-cupy-rocm"),
        "upstream_cupy":    os.path.join(baseline, "upstream-cupy"),
    },
    "notes": "host-side baseline; spec+SRPM from the Fedora project (fedpkg), "
             "test tree from the SRPM's own Source0 tarball.",
}
os.makedirs(baseline, exist_ok=True)
with open(os.path.join(baseline, "manifest.json"), "w") as f:
    json.dump(manifest, f, indent=2)
print("[stage-baseline] manifest -> cupy=%s spec=%s-%s patches=%d"
      % (manifest["cupy_version"], ver, rel, len(patches)))
PY
log "done -> $BASELINE_DIR"
