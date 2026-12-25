#!/bin/sh
# install_user_rpm.sh -- install user-supplied test RPM(s) over the repo version.
#
# Package-AGNOSTIC: it installs whatever .rpm files are present and does not
# know or care which packages they are. Pair it with a package-specific
# verify script (see verify_user_rpm_install.sh) for a sanity check.
#
# Reuse contract (for any package's test-infra Dockerfile):
#   COPY <dir-with-rpms>/  /tmp/rpms/
#   COPY install_user_rpm.sh  /usr/local/sbin/
#   COPY verify_<pkg>_install.sh /usr/local/sbin/verify_install.sh   # optional
#   RUN sh /usr/local/sbin/install_user_rpm.sh /tmp/rpms \
#         /usr/local/sbin/verify_install.sh \
#       && rm -rf /tmp/rpms
#
# Usage:
#   install_user_rpm.sh [RPM_DIR] [VERIFY_SCRIPT]
#
#   RPM_DIR        dir containing the test RPM(s).   Default: /tmp/rpms
#   VERIFY_SCRIPT  optional package-specific sanity-check script, run AFTER
#                  the install; its exit code becomes this script's exit code.
#
# Install flags (deliberately forceful for a test-RPM override):
#   -Uvh             upgrade (replaces the repo version the package manager laid down)
#   --oldpackage     permit a DOWNGRADE (test RPM release <= repo release)
#   --replacepkgs    tolerate re-installing the same package name cleanly
#   --nosignature    skip GPG (test RPMs are typically unsigned)
#
# Exit codes:
#   0  RPM(s) installed (and verify passed, if given) -- OR no RPMs present
#   1  rpm install failed
#   2  verify script failed

set -u

RPM_DIR=${1:-/tmp/rpms}
VERIFY_SCRIPT=${2:-}

# --- find any RPMs in the dir (POSIX: ls + 2>/dev/null) ---------------------
rpms=$(ls "$RPM_DIR"/*.rpm 2>/dev/null)
if [ -z "$rpms" ]; then
    echo "install_user_rpm: no .rpm in $RPM_DIR -- using repo version (nothing to do)"
    exit 0
fi

echo "install_user_rpm: installing test RPM(s) from $RPM_DIR:"
ls -la $rpms

# --- install (upgrade/downgrade) over the repo version ----------------------
if ! rpm -Uvh --oldpackage --replacepkgs --nosignature $rpms; then
    echo "install_user_rpm: ERROR: rpm install failed" >&2
    exit 1
fi
echo "install_user_rpm: install OK"

# --- optional package-specific sanity check ---------------------------------
if [ -n "$VERIFY_SCRIPT" ]; then
    if [ ! -f "$VERIFY_SCRIPT" ]; then
        echo "install_user_rpm: ERROR: verify script not found: $VERIFY_SCRIPT" >&2
        exit 2
    fi
    echo "install_user_rpm: running verify script: $VERIFY_SCRIPT"
    if ! sh "$VERIFY_SCRIPT"; then
        echo "install_user_rpm: ERROR: verify script failed" >&2
        exit 2
    fi
fi

exit 0
