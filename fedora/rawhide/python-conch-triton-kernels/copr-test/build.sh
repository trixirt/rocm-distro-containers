#!/bin/sh
# build.sh -- runs INSIDE the container.
#
# The COPR project is the source of truth. Per run:
#   1. resolve the latest python3-conch-triton-kernels in the copr repo
#   2. install exactly that binary (pinned by VER-REL)
#   3. find the copr build dir that produced it and fetch the SPEC from there
#   4. resolve Source: from THAT spec and stage its tests/ tree
#   5. run the GPU test suite against the installed RPM
#
# set -e: fail fast so the container exit code is meaningful for `docker wait`
# rc capture (run.sh).
set -ex

COPR_RESULTS="https://download.copr.fedorainfracloud.org/results/@ai-packagers-sig/agentic/fedora-rawhide-x86_64"
PKG_BIN=python3-conch-triton-kernels
PKG_SRC=python-conch-triton-kernels

# 1. the latest VER-REL in the copr repo
VR=$(dnf repoquery --qf '%{VERSION}-%{RELEASE}' "$PKG_BIN")
[ -n "$VR" ] || { echo "FATAL: $PKG_BIN not found in the copr repo -- check the @ai-packagers-sig/agentic project has a successful fedora-rawhide x86_64 build"; exit 1; }
echo "latest in copr repo: $PKG_BIN-$VR"

# 2. install exactly that version (pinned: no repo race mid-run)
dnf install -y "$PKG_BIN-$VR" \
  || { echo "FATAL: dnf install $PKG_BIN-$VR failed"; exit 1; }

# 3. the build dir that produced it (newest first; verified by the presence
#    of the binary RPM with exactly that VER-REL in the dir)
BUILDDIR=""
for D in $(wget -qO- "$COPR_RESULTS/" | grep -oE "[0-9]+-$PKG_SRC" | sort -t- -k1 -rn); do
  if wget -q --spider "$COPR_RESULTS/$D/$PKG_BIN-$VR.noarch.rpm"; then
    BUILDDIR=$D
    break
  fi
done
[ -n "$BUILDDIR" ] || { echo "FATAL: no copr build dir contains $PKG_BIN-$VR.noarch.rpm"; exit 1; }
echo "copr build dir: $BUILDDIR"

# The spec copr actually built -- source of truth for the test source.
wget -q -O "/work/$PKG_SRC.spec" "$COPR_RESULTS/$BUILDDIR/$PKG_SRC.spec"

# 4. resolve Source: from the copr spec (expanding %{url} / %{version})
#    and fetch it.
python3 - <<'PY'
import re, urllib.request
t = open("/work/python-conch-triton-kernels.spec").read()
def tag(n):
    m = re.search(rf"^{n}:\s*(\S+)", t, re.M)
    return m.group(1) if m else ""
ver, url = tag("Version"), tag("URL")
src = (tag("Source0") or tag("Source")).replace("%{url}", url).replace("%{version}", ver)
assert src.startswith("http"), f"could not resolve Source from copr spec: {src!r}"
print(f"fetching {src} (Version {ver})")
urllib.request.urlretrieve(src, "/work/conch.tar.gz")
PY

mkdir -p /src
tar xzf /work/conch.tar.gz -C /src
ROOT=$(ls -d /src/*/ | head -1)
mkdir -p /conch-tests
mv "$ROOT"tests /conch-tests
rm -rf /src /work/conch.tar.gz
# tests are now at /conch-tests/tests -- no conch/ package dir anywhere in
# that tree, so 'import conch' resolves to the INSTALLED copr RPM.

# 5. GPU test suite.
# Which GPU will run this? (same pattern as the libhipcxx / upstream lanes)
gpu=$(rocm_agent_enumerator | grep -v gfx000 -m1)
echo "Running on: $gpu"

# triton's amd backend is "active" only when torch sees a GPU:
#   AMDDriver.is_active() = torch.cuda.is_available() and torch.version.hip
# Fail fast with a clear message if the container has no GPU passthrough.
python3 - <<'EOF'
import torch
assert torch.version.hip is not None, "python3-torch is not a ROCm build"
assert torch.cuda.is_available(), \
    "no AMD GPU visible (run with --device /dev/kfd --device /dev/dri)"
print(f"torch {torch.__version__} (hip {torch.version.hip}), GPU available")
EOF

# Artifacts for out-of-band analysis (run.sh does `docker cp /results`).
mkdir -p /results
{
  date -u
  uname -a
  echo "copr build dir: $BUILDDIR"
  echo "installed: $(rpm -q "$PKG_BIN")"
  echo "spec source: $(grep -E '^Source' /work/$PKG_SRC.spec | head -1)"
  python3 - <<'EOF'
import sys, torch, triton, conch
print("python", sys.version.split()[0])
print("torch", torch.__version__, "(hip", str(torch.version.hip) + ")")
print("triton", triton.__version__)
print("cuda_available", torch.cuda.is_available())
print("device_count", torch.cuda.device_count())
if torch.cuda.is_available():
    print("device_name", torch.cuda.get_device_name(0))
print("conch from", conch.__file__)
EOF
  echo "rocm_agent_enumerator:"
  rocm_agent_enumerator
} > /results/env.txt
cat /results/env.txt

# Two tiers, same design as the upstream lane:
#   GATE     - spec parity: the RPM's %check runs only bev_pool_test.py.
#              Its rc is the lane's rc.
#   EXTENDED - the full upstream suite (18 files). Informational: results
#              analysis is deferred; the framework just collects.
cd /conch-tests/tests
export TRITON_DEFAULT_BACKEND=amd
python3 -c "import conch; print('import conch OK', conch.__file__)"

echo "==> GATE: bev_pool_test.py"
grc=0
python3 -m pytest -v --junitxml=/results/bev_pool.xml bev_pool_test.py || grc=$?

echo "==> EXTENDED: full suite (1h KILL timeout)"
erc=0
timeout -s KILL 3600 python3 -m pytest -v --junitxml=/results/full.xml *.py || erc=$?

# Verdict data for run.sh (always written, gate included).
jtag() { grep -oE "<testsuite[^>]*" "$1" 2>/dev/null | head -1 || echo "(no junit)"; }
{
  echo "copr build : $BUILDDIR"
  echo "rpm        : $(rpm -q "$PKG_BIN")"
  echo "gate       : rc=$grc  $(jtag /results/bev_pool.xml)"
  echo "extended   : rc=$erc  $(jtag /results/full.xml)"
} > /results/summary.txt
cat /results/summary.txt

# The GATE is what fails the lane.
[ "$grc" -eq 0 ]
