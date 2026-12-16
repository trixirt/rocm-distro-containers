FROM fedora:rawhide

RUN dnf update -y

RUN dnf -y builddep hiprt

RUN dnf -y install git patch

RUN git clone https://github.com/GPUOpen-LibrariesAndSDKs/HIPRT.git /HIPRT
RUN cd /HIPRT && git checkout 3.2.0.ceba893

COPY build.sh build.sh
COPY 0001-hiprt-soversion.patch /0001-hiprt-soversion.patch

CMD ["bash", "build.sh"]
