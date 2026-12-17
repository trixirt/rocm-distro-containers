FROM fedora:rawhide

RUN dnf update -y

RUN dnf -y builddep rocm-validation-suite
RUN dnf -y builddep rocm-transferbench

RUN dnf -y install git patch curl
RUN dnf -y install pciutils-devel numactl-devel

RUN git clone https://github.com/ROCm/ROCmValidationSuite.git /RVS
RUN cd /RVS && git checkout v1.8.0 && git submodule update --init --recursive

COPY build.sh build.sh

CMD ["bash", "build.sh"]
# CMD ["bash"]
