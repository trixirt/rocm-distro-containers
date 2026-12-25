#!/bin/sh
# stage-baseline.sh — stage the reference a failing test is compared against.
#
# Runs ON THE HOST (called from run-family.sh after the base build). It sources
# the spec + patches + SRPM AND the patched test tree from the SAME base image,
# so the reference is internally consistent -- i.e. exactly what the families
# run (current Rawhide python3-torch). (An earlier version mixed the vllm-tree
# clone's SRPM, 2.15.0, with the image's test tree, 2.14.1 -- a self-contradicting
# reference. This always pulls both halves from the one image.)
#
# Idempotent: no-op if manifest.json exists AND not forced (BASELINE_FORCE != 1).
# run-family.sh sets BASELINE_FORCE=1 when it (re)built the base image, so the
# reference re-stages to track the fresh base; on a reused base it's skipped.
#
# Stages to:
#   $BASELINE_DIR/fedora-torch/      the spec + its .patch files + the SRPM
#   $BASELINE_DIR/upstream-pytorch/  the patched test/ tree
#   $BASELINE_DIR/manifest.json      the map the root-cause prompt reads first
#
# Env overrides:
#   BASELINE_DIR    default $SCRIPT_DIR/baseline   (base/baseline/)
#   BASE_TAG        default torch-test-base         (the base image, the source)
#   BASELINE_FORCE  1 = re-stage even if manifest exists (set when base rebuilt)

set -u
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
BASELINE_DIR=${BASELINE_DIR:-$SCRIPT_DIR/baseline}
BASE_TAG=${BASE_TAG:-torch-test-base}
BASELINE_FORCE=${BASELINE_FORCE:-0}

log() { printf '[stage-baseline] %s\n' "$*"; }

if [ -f "$BASELINE_DIR/manifest.json" ] && [ "$BASELINE_FORCE" != "1" ]; then
    log "already staged: $BASELINE_DIR (skipping; BASELINE_FORCE=$BASELINE_FORCE)"
    exit 0
fi

# --- extract + reorganize ----------------------------------------------------
# Idempotent: update the clone if it exists (else clone), and re-extract a
# fresh tree each time (so a version change never leaves two trees around).
mkdir -p "$BASELINE_DIR/fedora-torch" "$BASELINE_DIR/upstream-pytorch"
pushd $BASELINE_DIR 
cd fedora-torch
if [ -d python-torch/.git ]; then
    log "python-torch already cloned -- git fetch + reset to origin"
    ( cd python-torch && BR=$(git rev-parse --abbrev-ref HEAD) \
        && git fetch --prune origin "$BR" && git reset --hard "origin/$BR" ) || \
    log "WARNING: git update failed (continuing with existing clone)"
else
    retry -d 1200 -j 600 -t 100 fedpkg clone --anonymous python-torch
fi
cd python-torch
retry -d 1200 -j 600 -t 100 fedpkg srpm
cd ..
cd ..
rm -rf "$BASELINE_DIR/upstream-pytorch"/* 2>/dev/null || true
cd upstream-pytorch
tar xf ../fedora-torch/python-torch/pytorch-*.tar.gz
cd ..
popd

log "fedora-torch/: $(ls "$BASELINE_DIR/fedora-torch" 2>/dev/null | tr '\n' ' ')"
if [ -d "$BASELINE_DIR/upstream-pytorch/test" ]; then
    log "test tree: $(find "$BASELINE_DIR/upstream-pytorch/test" -name '*.py' | wc -l) .py files"
else
    log "WARNING: no test tree staged"
fi

# --- write the manifest ------------------------------------------------------
python3 - "$BASELINE_DIR" "$BASE_TAG" <<'PY'
import json, os, re, glob, subprocess, sys
baseline, base_tag = sys.argv[1], sys.argv[2]
def q(c, t=60):
    try:
        r = subprocess.run(c, capture_output=True, text=True, timeout=t)
        return r.stdout.strip().splitlines()[0]
    except Exception:
        return ""
# the host has no torch -- resolve the real version from the container
torch_ver = q(["docker", "run", "--rm", "--entrypoint", "sh", base_tag,
               "-c", "python3 -c 'import torch; print(torch.__version__)'"])
spec = os.path.join(baseline, "fedora-torch", "python-torch.spec")
ver = rel = src0 = ""; patches = []
if os.path.exists(spec):
    t = open(spec).read()
    m = re.search(r'^Version:\s*(\S+)', t, re.M);  ver  = m.group(1) if m else ""
    m = re.search(r'^Release:\s*(\S+)', t, re.M);  rel  = m.group(1) if m else ""
    m = re.search(r'^Source0:\s*(\S+)', t, re.M);  src0 = m.group(1) if m else ""
    patches = [{"id": p, "name": n} for p, n in re.findall(r'^(Patch\d*):\s*(\S+)', t, re.M)]
hits = glob.glob(os.path.join(baseline, "fedora-torch", "**", "python-torch*.src.rpm"), recursive=True)
srpm = hits[0] if hits else ""
if srpm:
    vr = q(["rpm", "-qp", "--qf", "%{VERSION} %{RELEASE}", srpm]).split()
    if len(vr) >= 1 and vr[0]: ver = vr[0]
    if len(vr) >= 2 and vr[1]: rel = vr[1]
# if the spec version is still a macro (SRPM not staged), fall back to the container's torch version
if (not ver) or ver.startswith("%"):
    mm = re.match(r'(\d+\.\d+\.\d+)', torch_ver or "")
    if mm: ver = mm.group(1)
manifest = {
    "torch_version":   torch_ver,
    "fedora_spec":     {"version": ver, "release": rel, "source0": src0,
                        "srpm": os.path.basename(srpm) if srpm else None,
                        "patches": [{"id": p["id"], "name": p["name"]} for p in patches]},
    "locations": {
        "baseline_dir":     baseline,
        "fedora_torch":     os.path.join(baseline, "fedora-torch"),
        "upstream_pytorch": os.path.join(baseline, "upstream-pytorch"),
    },
    "notes": "host-side baseline; spec+patches+SRPM+test tree all from the SAME base image (consistent).",
}
os.makedirs(baseline, exist_ok=True)
with open(os.path.join(baseline, "manifest.json"), "w") as f:
    json.dump(manifest, f, indent=2)
print("[stage-baseline] manifest -> torch=%s spec=%s-%s patches=%d"
      % (manifest["torch_version"], ver, rel, len(patches)))
PY
log "done -> $BASELINE_DIR"
