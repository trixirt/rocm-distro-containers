#!/bin/sh
# verify_user_rpm_install.sh -- python3-cupy-rocm-specific sanity check, run
# AFTER the test RPM is installed by install_user_rpm.sh.
#
# Companion to install_user_rpm.sh (same contract as the python-torch one):
#   * runs after the rpm install (called by install_user_rpm.sh)
#   * exit 0 on success, non-zero on failure
#   * print the installed version + a brief functional sanity check
#
# NOTE: deliberately no GPU op here -- image builds run without a GPU attached.
# The first real device check is the per-family smoke test at run time.

set -e
echo "=== python3-cupy-rocm verify ==="
# 1. It imports and reports the version (confirms the override took effect).
python3 -c "import cupy; print('cupy', cupy.__version__, '| is_hip:', cupy.cuda.runtime.is_hip)"
# 2. Heavier submodule imports (catch a broken/partial install).
python3 -c "import cupyx.scipy.linalg, cupyx.scipy.sparse, cupyx.jit; print('cupyx imports OK')"
echo "=== python3-cupy-rocm verify OK ==="
