FROM fedora:rawhide

RUN dnf update -y
RUN dnf install -y rocm-transferbench

COPY test.sh test.sh

CMD ["bash", "test.sh"]
