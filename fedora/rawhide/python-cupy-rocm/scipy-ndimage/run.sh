#!/bin/sh
# Runs the scipy-ndimage test. The shared logic (build the cupy-test-base image if
# it is missing or >2 days old, stage the host-side baseline, build the thin
# family image, run it on a GPU, and collect logs + status.json into
# ./output/) lives in ../base/run-family.sh. Invoke from this dir:
#   cd scipy-ndimage && ./run.sh
exec "$(cd "$(dirname "$0")" && pwd)/../base/run-family.sh" "$@"
