FROM fedora:rawhide

RUN dnf update -y

# python3-triton from MAIN rawhide (this lane has no "preview" in the name:
# it tracks the current Fedora package, not the pending submission).
#
# gcc + python3-devel are the amd backend's hip_utils JIT runtime
# dependencies (driver.c is compiled at first driver use); they are
# declared as Requires: in the spec -- until a build carrying that lands
# in rawhide they are installed explicitly here.
# python3-torch: needed by the backend tests (is_active + kernel launch);
# it pulls in python3-numpy.
RUN dnf install -y \
    python3-triton \
    python3-torch \
    python3-pytest \
    amdsmi \
    rocminfo \
    gcc \
    python3-devel

# The Fedora smoke tests (same files as the package's %check, Source10-12)
COPY *.py /tests/
COPY test.sh /

CMD ["/test.sh"]
