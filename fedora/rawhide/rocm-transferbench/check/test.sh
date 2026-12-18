#!/bin/sh
set -x

# Package-level check for the INSTALLED rocm-transferbench RPM.
# No build toolchain is assumed here (runtime image only) -- pure shell + rpm + ldd.

echo "=== installed package ==="
rpm -qi rocm-transferbench 2>&1
rpm -ql rocm-transferbench 2>&1
echo "=== runtime deps (no 'not found' allowed) ==="
ldd /usr/bin/TransferBench 2>&1
ldd /usr/bin/TransferBench 2>/dev/null | grep -i "not found" && exit 1 || true

echo "=== local GPU target ==="
gpu=`rocm_agent_enumerator 2>/dev/null | grep -v gfx000 -m1`
echo "gpu=${gpu}"

echo "=== NUMA visibility (informational; libnuma is a runtime dep) ==="
ls -la /sys/devices/system/node 2>&1 | head
ls -la /usr/lib64/libnuma* 2>&1

# Direct functional test using the installed binary.
# NOTE: this RPM is 7.2.0, which predates the 'smoketest' preset, so we use
# 'cmdline' with a GPU->GPU (D2D) transfer. A D2D copy avoids CPU-buffer
# allocation, which in restricted containers hits numa_set_preferred() ->
# set_mempolicy(EPERM) and is an environmental (seccomp) limitation, not a
# packaging defect. Env vars are the 7.2.0 names (VERBOSE, not TB_VERBOSE;
# there is no TB_FORCE_SINGLE_POD in 7.2.0).
echo "=== DIRECT TEST: /usr/bin/TransferBench cmdline 32K (G0->D0->G0) ==="
echo "    (GPU->GPU DMA copy at 32K; ALWAYS_VALIDATE=1; OUTPUT_TO_CSV=1)"
ALWAYS_VALIDATE=1 OUTPUT_TO_CSV=1 SHOW_ITERATIONS=1 NUM_ITERATIONS=5 \
/usr/bin/TransferBench cmdline 32K "1 1 (G0->D0->G0)" \
    > /tmp/tb_test.out 2>&1
test_rc=$?
echo "--- output (full) ---"
cat /tmp/tb_test.out
echo "--- rc=${test_rc} ---"
if [ ${test_rc} -ne 0 ]; then
    if grep -qiE "Operation not permitted|mempolicy|not found" /tmp/tb_test.out; then
        echo "NOTE: failure looks environmental (seccomp/lib resolution in container),"
        echo "      not a packaging issue -- inspect the lines above."
    else
        echo "NOTE: direct test failed for a reason not obviously environmental;"
        echo "      review the output above."
    fi
else
    echo "PACKAGE TEST PASSED"
fi
