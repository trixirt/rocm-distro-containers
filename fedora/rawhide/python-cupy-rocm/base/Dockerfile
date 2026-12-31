# Shared base image for ALL the python-cupy-rocm test families (core, math,
# scipy-special, ...). It does the expensive, identical work ONCE:
#   * install python3-cupy-rocm + the test-only deps (scipy as the CPU
#     reference, pytest + the randomized/time-boxed gate plugins)
#   * stage the full upstream test tree (tests/ lives only in the SRPM's
#     %prep output, not in the installed RPM)
# Family Dockerfiles then only do: FROM cupy-test-base; COPY test_<x>.py + test.sh.
# The <family>/run.sh scripts build this image only if it is missing or older
# than 2 days (BASE_MAX_AGE_S), so a fresh Rawhide + cupy is picked up.
FROM fedora:rawhide

RUN dnf update -y

# python3-cupy-rocm brings the ROCm runtime libs (hipblas, rocblas, ...).
# Test-only deps: scipy (CPU reference the cupyx tests compare against),
# numpy, pytest + the two plugins the gates rely on:
#   python3-pytest-randomly  - shuffle test order (coverage across runs)
#   python3-pytest-timeout   - per-test watchdog (kills a hung test)
# python3-mypy for the typing family (the mypy-based stub tests).
RUN dnf install -y \
    curl \
    python3-cupy-rocm \
    python3-scipy \
    python3-numpy \
    python3-pytest \
    python3-pytest-randomly \
    python3-ml-dtypes \
    python3-pytest-timeout \
    python3-mypy \
    rpm-build \
    rocminfo

# Optional: override the repo cupy with a test RPM dropped into base/rpms/.
# install_user_rpm.sh is package-AGNOSTIC (installs whatever .rpm is present,
# with --oldpackage so a downgrade is allowed). verify_user_rpm_install.sh is
# the cupy-specific sanity check (import + version + cupyx submodule imports).
# The dir keeps a README so COPY succeeds even when empty; with no .rpm the
# installer is a no-op and the build proceeds on the repo cupy.
COPY rpms/ /tmp/rpms/
COPY install_user_rpm.sh verify_user_rpm_install.sh /usr/local/sbin/
RUN sh /usr/local/sbin/install_user_rpm.sh /tmp/rpms /usr/local/sbin/verify_user_rpm_install.sh \
    && rm -rf /tmp/rpms

# Stage the full upstream test suite (method from ../check/): fetch the cupy
# SRPM and run %prep so the cupy source tree (with tests/) lands in
# ~/rpmbuild/BUILD. The installed RPM does not ship tests/.
# %prep itself is light (autosetup + a sed + license renames), BUT `rpmbuild
# -bp` on an installed SRPM still enforces the SRPM's BuildRequires (fdupes,
# gcc-c++, python3-devel, python3dist(cython/fastrlock/setuptools/wheel),
# rocm-rpm-macros, ...), so builddep is required.
RUN dnf download --source python3-cupy-rocm \
 && rpm -ihv --nosignature python-cupy-rocm*.src.rpm \
 && dnf -y builddep ~/rpmbuild/SPECS/python-cupy-rocm.spec \
 && rpmbuild -bp ~/rpmbuild/SPECS/python-cupy-rocm.spec

# Stage the upstream TEST tree from the PyPI sdist of the INSTALLED cupy
# version. The rawhide SRPM's %prep tree does NOT contain tests/ (the spec
# builds from a git-archive-style tarball where tests/ is export-ignored), so
# the families cannot use it. The PyPI `cupy` sdist is the same source
# (Fedora only hipifies the build); pinning the version to the installed
# RPM keeps the tests matched to what is actually tested. Extracted to
# /opt/cupy-tests (test.sh cd's to /opt/cupy-tests/tests first).
RUN set -eux; \
    V=$(rpm -q --qf '%{VERSION}' python3-cupy-rocm); \
    U=$(python3 -c "import json, urllib.request; d = json.load(urllib.request.urlopen('https://pypi.org/pypi/cupy/$V/json')); print([u['url'] for u in d['urls'] if u['packagetype'] == 'sdist'][0])"); \
    curl -fL --retry 5 -o /tmp/cupy-sdist.tar.gz "$U"; \
    mkdir -p /opt/cupy-tests; \
    tar xzf /tmp/cupy-sdist.tar.gz -C /opt/cupy-tests --strip-components=1; \
    rm -f /tmp/cupy-sdist.tar.gz; \
    ls /opt/cupy-tests/tests

# NOTE: the root-cause baseline (spec + the %prep'd test tree + a manifest) is
# staged ON THE HOST by stage-baseline.sh (called from run-family.sh after the
# base build), not in this image -- the AI that analyzes failures runs on the
# host, so the reference has to be host-side (base/baseline/), not baked into
# the image. The image does keep the raw ~/rpmbuild tree, which
# stage-baseline.sh `docker cp`s out for the test-tree reference.
