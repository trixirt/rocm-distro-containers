#!/bin/sh
# set -e: fail fast so the container exit code is meaningful for `docker wait`
# rc capture.
set -ex

# Which GPU will run this? (same pattern as the libhipcxx lane)
gpu=$(rocm_agent_enumerator | grep -v gfx000 -m1)
echo "Running on: $gpu"

# triton 3.8.0's amd backend is "active" only when torch sees a GPU:
#   AMDDriver.is_active() = torch.cuda.is_available() and torch.version.hip
# Fail fast with a clear message if the container has no GPU passthrough.
python3 - <<'EOF'
import torch
assert torch.version.hip is not None, "python3-torch is not a ROCm build"
assert torch.cuda.is_available(), \
    "no AMD GPU visible (run with --device /dev/kfd --device /dev/dri)"
print(f"torch {torch.__version__} (hip {torch.version.hip}), GPU available")
EOF

# Build the wheel the same way the RPM does (%pyproject_wheel).
# --no-build-isolation: setuptools/wheel/setuptools-scm all come from dnf.
# --no-deps: torch/triton/einops come from dnf, never from PyPI.
python3 -m pip wheel . --no-deps --no-build-isolation -w dist/

# Install the built wheel (the artifact under test).
python3 -m pip install --no-deps --no-index dist/*.whl

# Artifacts for out-of-band analysis (run.sh does `docker cp /results`).
mkdir -p /results/wheel
cp dist/*.whl /results/wheel/
{
  date -u
  uname -a
  python3 - <<'EOF'
import sys, torch, triton, conch
print("python", sys.version.split()[0])
print("torch", torch.__version__, "(hip", str(torch.version.hip) + ")")
print("triton", triton.__version__)
print("cuda_available", torch.cuda.is_available())
print("device_count", torch.cuda.device_count())
if torch.cuda.is_available():
    print("device_name", torch.cuda.get_device_name(0))
print("conch", getattr(conch, "__version__", "unknown"))
EOF
  echo "rocm_agent_enumerator:"
  rocm_agent_enumerator
} > /results/env.txt
cat /results/env.txt

# GPU test suite. Two runs:
#   GATE     - spec parity: the RPM's %check runs only bev_pool_test.py.
#              Its rc is the lane's rc (a future version skew that breaks
#              conch shows up here first).
#   EXTENDED - the full upstream suite (18 test files, ~1400 tests).
#              Informational for now: we are collecting the rawhide baseline
#              before deciding whether it gates. Always run, even when the
#              gate is red, so a breakage day shows the scope of it.
# The lane tracks rawhide on purpose: no version pinning. Whichever
# torch/triton pair rawhide has at build time is what gets tested.
export TRITON_DEFAULT_BACKEND=amd
python3 -c "import conch; print('import conch OK')"

echo "==> GATE: tests/bev_pool_test.py"
grc=0
python3 -m pytest -v --junitxml=/results/bev_pool.xml tests/bev_pool_test.py || grc=$?

echo "==> EXTENDED: tests/ (full suite, 1h KILL timeout)"
erc=0
timeout -s KILL 3600 python3 -m pytest -v --junitxml=/results/full.xml tests/ || erc=$?

# Verdict data for run.sh (always written, gate included).
jtag() { grep -oE "<testsuite[^>]*" "$1" 2>/dev/null | head -1 || echo "(no junit)"; }
{
  echo "gate     tests/bev_pool_test.py : rc=$grc  $(jtag /results/bev_pool.xml)"
  echo "extended tests/ (18 files)      : rc=$erc  $(jtag /results/full.xml)"
} > /results/summary.txt
cat /results/summary.txt

# The GATE is what fails the lane.
[ "$grc" -eq 0 ]
