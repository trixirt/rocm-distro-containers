FROM fedora:rawhide

RUN dnf update -y

# conch-triton-kernels is a pure-Python triton-kernels wheel: no C++
# toolchain (unlike the libhipcxx lane: no cmake/hipcc/gtest).
# Build = pip wheel, test = pytest against a real AMD GPU.
#
# GPU devices are passed through at run time:
#   docker run --rm --device /dev/kfd --device /dev/dri <image>
#
# One command per RUN: when a step fails, the error points at exactly
# that layer.
RUN dnf install -y \
 wget2 wget2-wget \
 python3-pip \
 python3-setuptools \
 python3-setuptools_scm \
 python3-wheel \
 python3-torch \
 python3-triton \
 python3-einops \
 python3-pytest \
 rocminfo \
 time

# Same source as the RPM:  Source: %{url}/archive/refs/tags/v%{version}.tar.gz
# (https://github.com/stackav-oss/conch/archive/refs/tags/v1.3.tar.gz)
RUN wget -q -O /conch-1.3.tar.gz \
      https://github.com/stackav-oss/conch/archive/refs/tags/v1.3.tar.gz

RUN mkdir -p /conch

RUN tar xzf /conch-1.3.tar.gz -C /conch

# %prep deletions from python-conch-triton-kernels.spec
RUN rm -rf /conch/conch-1.3/.github /conch/conch-1.3/benchmarks /conch/conch-1.3/docs /conch/conch-1.3/tools /conch/conch-1.3/conch_cuda_ext

WORKDIR /conch/conch-1.3

COPY build.sh build.sh

CMD ["bash", "build.sh"]
