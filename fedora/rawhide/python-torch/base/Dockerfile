# Shared base image for ALL the python-torch test families (nn, autograd, ao,
# optim, dynamo, ...). It does the expensive, identical work ONCE:
#   * install python3-torch + its runtime Requires (triton, gcc-c++, ...)
#   * stage the full upstream test source tree (test/ lives only in the SRPM's
#     %prep output, not in the installed RPM)
#   * install the pytest tooling the time-boxed, randomized gates rely on
# Family Dockerfiles then only do: FROM torch-test-base; COPY test_<x>.py + test.sh.
# The <family>/run.sh scripts build this image only if it is missing or older
# than 2 days (BASE_MAX_AGE_S), so a fresh Rawhide + torch is picked up.
FROM fedora:rawhide

RUN dnf update -y

# python3-torch plus the Requires the rebuilt torch declares: python3-triton
# for inductor's Triton codegen, gcc-c++ + python3-devel for runtime JIT.
RUN dnf install -y \
    python3-torch \
    python3-triton \
    gcc-c++ \
    python3-devel \
    rocminfo \
    openssl

# Optional: override the repo torch with a test RPM dropped into base/rpms/.
# install_user_rpm.sh is package-AGNOSTIC (installs whatever .rpm is present,
# with --oldpackage so a downgrade is allowed). verify_user_rpm_install.sh is
# the torch-specific sanity check (import + a tiny tensor op). Both scripts
# carry a reuse contract for other package test-infra (see their headers).
# The dir keeps a README so COPY succeeds even when empty; with no .rpm the
# installer is a no-op and the build proceeds on the repo torch.
COPY rpms/ /tmp/rpms/
COPY install_user_rpm.sh verify_user_rpm_install.sh /usr/local/sbin/
RUN sh /usr/local/sbin/install_user_rpm.sh /tmp/rpms /usr/local/sbin/verify_user_rpm_install.sh \
    && rm -rf /tmp/rpms

# Stage the full upstream test suite (method from ../check/): fetch the torch
# SRPM, install its build deps (which cover the test deps: expecttest, psutil,
# filecheck, hypothesis, ...), and run %prep so the pytorch source tree (with
# test/) lands in ~/rpmbuild/BUILD. The installed RPM does not ship test/.
# Also the pytest plugins the gates use:
#   python3-pytest-randomly  - shuffle test order (coverage across runs)
#   python3-pytest-timeout   - per-test watchdog (kills a hung test)
RUN dnf install -y python3-pytest python3-pytest-randomly python3-pytest-timeout python3-expecttest python3-psutil python3-numpy python3-parameterized rpm-build \
 && dnf download --source python3-torch \
 && rpm -ihv --nosignature python-torch*.src.rpm \
 && dnf -y builddep ~/rpmbuild/SPECS/python-torch.spec \
 && rpmbuild -bp ~/rpmbuild/SPECS/python-torch.spec

# NOTE: the root-cause baseline (spec + patches + the patched test tree + a
# manifest) is staged ON THE HOST by stage-baseline.sh (called from run-family.sh
# after the base build), not in this image -- the AI that analyzes failures runs
# on the host, so the reference has to be host-side (base/baseline/), not baked
# into the image. The image does keep the raw ~/rpmbuild tree, which
# stage-baseline.sh `docker cp`s out for the patched test/ reference.
