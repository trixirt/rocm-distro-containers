#!/bin/sh
# verify_user_rpm_install.sh -- python3-torch-specific sanity check, run AFTER
# the test RPM is installed by install_user_rpm.sh.
#
# This is the torch-specific companion to install_user_rpm.sh. For another
# package, write your own verify_<pkg>_install.sh with the SAME contract:
#   * runs after the rpm install (called by install_user_rpm.sh)
#   * exit 0 on success, non-zero on failure
#   * print the installed version + a brief functional sanity check
#
# Example for a different package (python3-numpy):
#   set -e
#   python3 -c "import numpy; print('numpy', numpy.__version__)"
#   python3 -c "import numpy as np; assert (np.ones(3)+1).sum() == 3.0"
#
# Keep it cheap and self-contained -- this runs during image build.

set -e
echo "=== python3-torch verify ==="
# 1. It imports and reports the version (confirms the override took effect).
python3 -c "import torch; print('torch', torch.__version__, '| hip:', torch.version.hip)"
# 2. A minimal functional check (catches a broken/partial install).
python3 -c "import torch; x = torch.randn(4, 4); assert x.shape == (4, 4) and torch.isfinite(x.sum()); print('tensor ops OK')"
echo "=== python3-torch verify OK ==="
