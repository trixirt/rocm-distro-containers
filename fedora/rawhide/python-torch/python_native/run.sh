#!/bin/sh
# Runs the python_native test. The shared logic (build the torch-test-base image if it
# is missing or >2 days old, build the thin python_native image, run it on a GPU, and
# collect logs into ./output/) lives in ../base/run-family.sh. Invoke from this
# dir:
#   cd python_native && ./run.sh
exec "$(cd "$(dirname "$0")" && pwd)/../base/run-family.sh" "$@"
