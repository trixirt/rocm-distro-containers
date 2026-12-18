#!/bin/sh

date                       2>&1 | tee -a /test.log
uname -a                   2>&1 | tee -a /test.log
rocminfo                   2>&1 | tee -a /test.log
rpm -q python3-triton python3-torch python3-numpy python3-pytest amdsmi 2>&1 | tee -a /test.log
python3 -c "import triton; print('triton', triton.__version__)" 2>&1 | tee -a /test.log

# Fedora smoke test suite (the same files the package runs in %check):
#   default-backend.py  - entry-point registration + auto-detected default driver
#   nvidia-backend.py   - the nvidia backend must fail gracefully (AMD-target build)
#   amd-backend.py      - positive AMD GPU checks via amdsmi (skip without a GPU)
python3 -m pytest -v -v \
    /tests/default-backend.py \
    /tests/nvidia-backend.py \
    /tests/amd-backend.py 2>&1 | tee -a /test.log

echo "use docker cp <container>:/test.log ."
bash
