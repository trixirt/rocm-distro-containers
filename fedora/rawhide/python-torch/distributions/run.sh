#!/bin/sh
# Runs the distributions test. The shared logic (build the torch-test-base
# image if it is missing or >2 days old, build the thin distributions image,
# run it on a GPU, and collect logs into ./output/) lives in
# ../base/run-family.sh. Invoke from this dir:
#   cd distributions && ./run.sh
exec "$(cd "$(dirname "$0")" && pwd)/../base/run-family.sh" "$@"
