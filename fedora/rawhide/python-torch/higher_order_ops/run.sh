#!/bin/sh
# Runs the higher_order_ops test. The shared logic (build the torch-test-base image if it
# is missing or >2 days old, build the thin higher_order_ops image, run it on a GPU, and
# collect logs into ./output/) lives in ../base/run-family.sh. Invoke from this
# dir:
#   cd higher_order_ops && ./run.sh
exec "$(cd "$(dirname "$0")" && pwd)/../base/run-family.sh" "$@"
