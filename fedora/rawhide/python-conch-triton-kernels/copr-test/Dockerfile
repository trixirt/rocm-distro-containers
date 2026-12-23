FROM fedora:rawhide

RUN dnf update -y

# Test tooling only. Everything copr-specific (RPM, spec, test source) is
# fetched at RUN time by build.sh -- the copr project is the source of truth,
# and every run tests the LATEST copr build against the current rawhide
# closure (torch/triton/numpy arrive via the RPM's own Requires).
RUN dnf install -y \
 wget2 wget2-wget \
 python3-pytest \
 python3-einops \
 rocminfo \
 time

# The copr repo (trusted; gpgcheck=1 + pubkey come with it).
RUN dnf config-manager addrepo --from-repofile=https://copr.fedorainfracloud.org/coprs/g/ai-packagers-sig/agentic/repo/fedora-rawhide/group_ai-packagers-sig-agentic-fedora-rawhide.repo

WORKDIR /work

COPY build.sh build.sh

CMD ["bash", "build.sh"]
