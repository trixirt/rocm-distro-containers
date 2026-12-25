#!/bin/sh
# Runs the check test (a legacy duplicate of the nn suite). The shared logic
# (build the torch-test-base image if it is missing or >2 days old, build the
# thin check image, run it on a GPU, and collect logs into ./output/) lives in
# ../base/run-family.sh. Invoke from this dir:
#   cd check && ./run.sh
exec "$(cd "$(dirname "$0")" && pwd)/../base/run-family.sh" "$@"
