#!/bin/sh
# base/mock.sh — python-torch rebuild loop for trying out patches.
#
# Why: while root-causing a test failure (see the base/ artifacts), the fastest
# way to confirm a hypothesis is "patch the spec/source, rebuild python3-torch,
# re-run the failing test, repeat". This makes that a tight loop, reusing the
# patterns already in the vllm tree:
#   * /sfs/rocm/vllm.sh               - fedpkg srpm + `mock -r … --localrepo … --chain`
#   * …/python-numba/fetch.sh         - the spec is the source of truth for
#                                       Version + upstream (Source0)
#   * …/mock.sh                       - the thin `mock -r … --localrepo … --chain $@`
#
# Everything stays under base/ :
#   base/work/python-torch/   the packaging clone (spec + patches + source tarballs)
#   base/output/              the mock local repo — freshly built RPMs land here
#
# The loop (trying a patch hypothesis):
#   1. ./mock.sh fetch                          # once: stage spec+source under base/work
#   2. edit  work/python-torch/python-torch.spec  # add a Patch:NN + %patch, or tweak a
#      (or a file inside SOURCES/pytorch-*)         # file in the upstream source
#   3. ./mock.sh build                          # fedpkg srpm + mock --chain -> base/output/
#   4. run the family test against base/output/ # the freshly built python3-torch RPM
#   5. still failing? edit the patch, ./mock.sh build again
#
# Quick one-shot variant: ./mock.sh try /path/to/my-fix.patch [family]
#   applies the patch (patch -p1, numbered backup so it can be reverted), builds,
#   and — if a family name is given — runs that family's run.sh against base/output/.
#
# Env overrides:
#   MOCK_CONFIG  (default fedora-rawhide-x86_64)
#   BRANCH       (default rawhide)
#   PKG          (default python-torch)
#   REF_CLONE    (default: the vllm-tree clone if present) — reuse its spec+source
#   WORK_DIR     (default $SCRIPT_DIR/work)
#   OUTPUT_DIR   (default $SCRIPT_DIR/output)

set -u
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
WORK_DIR=${WORK_DIR:-$SCRIPT_DIR/work}
OUTPUT_DIR=${OUTPUT_DIR:-$SCRIPT_DIR/output}
MOCK_CONFIG=${MOCK_CONFIG:-fedora-rawhide-x86_64}
BRANCH=${BRANCH:-rawhide}
PKG=${PKG:-python-torch}
REF_CLONE=${REF_CLONE:-/sfs/rocm/vllm/fedora-rawhide-rawhide/python-torch}

log() { printf '[mock.sh] %s\n' "$*"; }

fetch() {
    log "ensuring $PKG under $WORK_DIR/$PKG"
    mkdir -p "$WORK_DIR" "$OUTPUT_DIR"
    if [ -d "$WORK_DIR/$PKG" ]; then
        log "already staged; refreshing branch $BRANCH"
        ( cd "$WORK_DIR/$PKG" && ( fedpkg switch-branch "$BRANCH" 2>/dev/null || git pull --ff-only ) ) \
            || log "warning: branch refresh failed (continuing with what's staged)"
    elif [ -n "$REF_CLONE" ] && [ -f "$REF_CLONE/$PKG.spec" ]; then
        log "reusing existing clone $REF_CLONE (spec + source tarballs)"
        cp -a "$REF_CLONE" "$WORK_DIR/$PKG"
        # drop any stale SRPM so `fedpkg srpm` rebuilds from the current spec
        rm -f "$WORK_DIR/$PKG"/*.src.rpm
    else
        log "fedpkg clone $PKG @ $BRANCH"
        ( cd "$WORK_DIR" && fedpkg clone "$PKG" ) || { log "fedpkg clone failed"; exit 1; }
        ( cd "$WORK_DIR/$PKG" && fedpkg switch-branch "$BRANCH" )
    fi
    # The spec is the source of truth for version + upstream (python-numba pattern).
    ( cd "$WORK_DIR/$PKG"
      echo "[mock.sh] spec Version : $(grep -E '^[Vv]ersion:|pypi_version' "$PKG.spec" | head -1)"
      echo "[mock.sh] spec Release : $(grep -E '^Release:' "$PKG.spec" | head -1)"
      echo "[mock.sh] spec Source0 : $(grep -E '^Source0:' "$PKG.spec" | head -1)"
      echo "[mock.sh] patches      : $(grep -cE '^Patch[0-9]*:' "$PKG.spec")  declared"
      echo "[mock.sh] source tars  : $(ls *.tar.gz 2>/dev/null | wc -l)  in the clone"
    )
}

build() {
    [ -d "$WORK_DIR/$PKG" ] || { log "no $WORK_DIR/$PKG — run '$0 fetch' first"; exit 1; }
    cd "$WORK_DIR/$PKG"
    log "fedpkg srpm (SRPM from the current spec + source)"
    fedpkg srpm 2>&1 | tail -25
    srpm=$(ls -t "$HOME"/rpmbuild/SRPMS/*.src.rpm ./*.src.rpm 2>/dev/null | head -1)
    [ -n "$srpm" ] && [ -f "$srpm" ] || { log "no SRPM produced"; exit 1; }
    cp -f "$srpm" "$OUTPUT_DIR/"
    n=$(basename "$srpm")
    log "staged $OUTPUT_DIR/$n"
    log "mock -r $MOCK_CONFIG --localrepo=$OUTPUT_DIR --chain $n"
    mock -r "$MOCK_CONFIG" --localrepo="$OUTPUT_DIR" --chain "$OUTPUT_DIR/$n"
    rc=$?
    if [ "$rc" -eq 0 ]; then log "BUILD OK  ->  $OUTPUT_DIR"; else log "BUILD FAILED (rc=$rc)"; fi
    return "$rc"
}

# Apply a patch (patch -p1, numbered .orig backups so it can be reverted), then build.
try() {
    patch=$1; fam=${2:-}
    [ -d "$WORK_DIR/$PKG" ] || { log "no $WORK_DIR/$PKG — run '$0 fetch' first"; exit 1; }
    log "applying patch: $patch"
    ( cd "$WORK_DIR/$PKG" && patch -p1 --backup --backup-number -f < "$patch" ) \
        || { log "patch did not apply cleanly (check paths / -p level)"; exit 1; }
    build || return $?
    if [ -n "$fam" ]; then
        log "running family '$fam' against $OUTPUT_DIR"
        ( cd "$SCRIPT_DIR/../$fam" && OUTPUT_DIR="$OUTPUT_DIR" ./run.sh )
    fi
}

clean() {
    log "mock -r $MOCK_CONFIG --localrepo=$OUTPUT_DIR clean"
    mock -r "$MOCK_CONFIG" --localrepo="$OUTPUT_DIR" clean 2>&1 | tail -5
    log "removing $WORK_DIR/$PKG"
    rm -rf "$WORK_DIR/$PKG"
    log "clean done (kept $OUTPUT_DIR RPMs — rm them manually if you want a full reset)"
}

case "${1:-}" in
    fetch) fetch ;;
    build) build ;;
    try)   [ -n "${2:-}" ] || { log "usage: $0 try <patch> [family]"; exit 2; }; try "$2" "${3:-}" ;;
    clean) clean ;;
    -h|--help|"")
        sed -n '2,55p' "$0" | sed 's/^# \{0,1\}//'
        exit 2 ;;
    *) log "unknown '$1' (want fetch|build|try|clean)"; exit 2 ;;
esac
