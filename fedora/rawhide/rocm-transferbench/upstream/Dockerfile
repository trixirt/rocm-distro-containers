FROM fedora:rawhide

RUN dnf update -y

RUN dnf -y builddep rocm-transferbench

RUN dnf -y install git patch curl ninja numactl-devel rocminfo

RUN git clone https://github.com/ROCm/TransferBench.git /TransferBench
RUN cd /TransferBench && git checkout v1.71.02

COPY build.sh build.sh

CMD ["bash", "build.sh"]
