#!/bin/sh
# qwen4: minimal repro for the hipblasSgemm INTERNAL_ERROR hit by the Qwen4
# 35B A3B (qwen4exp) F32 projections through ollama/llama.cpp.
#
# Every qwen4exp F32 projection with more than 8 token columns goes through
# hipblasSgemm in ggml (the MMVF/MMF kernels do not cover F32 weights with
# >8 columns on RDNA). The shapes below are the model's F32 projections for a
# 23-token prompt; the original crash (ollama 0.40.24, llama.cpp b13448,
# ROCm 10.2) aborted in ggml_cuda_mul_mat_cublas_impl with
# CUBLAS_STATUS_INTERNAL_ERROR on the first such gemm of the prefill, on the
# 7950X3D iGPU (gfx1036 APU agent, 64 GiB shared, NO_VMM).
#
# The matrix runs on every visible device: the gfx1036 APU is the failing
# target, the gfx1100 W7900 dGPU is the passing control.
#
# Characterization (ROCm 10.2): the failure is in the rocBLAS
# gfx10-3-generic (family ISA, base gfx1030) build. A rocBLAS test build with
# exact gfx1036 passes the identical shapes on the same APU. Fedora's
# %rocm_gpu_list_default macro carries gfx10-3-generic and no exact gfx103x
# archs (the base rawhide rocblas.spec already uses the exact list).
# The gfx10-3-generic *ggml-hip* kernels are fine on the APU (qwen3.8 runs),
# so only the rocBLAS Tensile path is affected.
#
# Exit status: 0 = all shapes succeeded on all devices, 1 = at least one failed.

LOG=/test.log

date                    2>&1 | tee -a $LOG
uname -a                2>&1 | tee -a $LOG
rpm -q hipblas rocblas rocm-core 2>&1 | tee -a $LOG
rocminfo                2>&1 | tee -a $LOG

# arch tokens embedded in the installed rocblas (Tensile Kernels hsaco/selection
# data is keyed by arch; note gfx10-3-generic compiles to the gfx1030 base ISA,
# so "gfx1030 without gfx1036" = family-generic build, "gfx1036 present" = exact)
printf '\n== arch tokens in installed librocblas ==\n' | tee -a $LOG
RL=$(ls /opt/rocm/lib/librocblas.so.* 2>/dev/null | head -1 || true)
if [ -n "$RL" ]; then
    strings "$RL" | grep -oE 'gfx[0-9]{3,4}' | sort | uniq -c | sort -rn | head -15 | tee -a $LOG
else
    echo "librocblas not found under /opt/rocm/lib" | tee -a $LOG
fi

# rebuild so the exact compile line is in /test.log (already built at image time)
g++ -O2 -std=c++17 -D__HIP_PLATFORM_AMD__ -o /qwen4/repro-hipblas \
    /qwen4/repro-hipblas-sgemm.cpp -lhipblas -lrocblas -lamdhip64 2>&1 | tee -a $LOG

FAILS=0
FIRST_FAIL_DEV=""

run() {
    dev=$1; m=$2; k=$3; n=$4; ws=$5; label=$6
    printf '\n== dev%s %s (m=%d k=%d n=%d workspace=%dMiB) ==\n' "$dev" "$label" "$m" "$k" "$n" "$ws" | tee -a $LOG
    /qwen4/repro-hipblas -d "$dev" -m "$m" -k "$k" -n "$n" -ws "$ws" -iter 2 > /tmp/repro-last.log 2>&1
    rc=$?
    tee -a $LOG < /tmp/repro-last.log
    if [ $rc -ne 0 ]; then
        [ -n "$FIRST_FAIL_DEV" ] || FIRST_FAIL_DEV=$dev
        printf 'FAIL: dev%s %s -> exit %d\n' "$dev" "$label" "$rc" | tee -a $LOG
        FAILS=$((FAILS + 1))
    fi
}

# one full matrix per visible device
/qwen4/repro-hipblas -l > /tmp/devs.log
tee -a $LOG < /tmp/devs.log
while IFS= read -r line; do
    [ -n "$line" ] || continue
    dev=${line%%:*}
    printf '\n########## device %s: %s ##########\n' "$dev" "${line#*: }" | tee -a $LOG

    printf '\n-- candidate qwen4exp F32 projections (23-token prompt => n=23) --\n' | tee -a $LOG
    run "$dev" 12288 2048 23 32 "wqkv_z     {2048 x 12288}"
    run "$dev"  4096 2048 23 32 "ssm_out    {2048 x 4096}"
    run "$dev"  8192 2048 23 32 "output     {2048 x 8192}"
    run "$dev"   256 2048 23 32 "moe gate   {2048 x 256}"
    run "$dev"    64 2048 23 32 "beta/alpha {2048 x 64}"

    printf '\n-- n-boundary controls (ggml uses MMVF for n<=8, hipblas for n>=9) --\n' | tee -a $LOG
    run "$dev" 12288 2048  8 32 "n=8 (MMVF-side control)"
    run "$dev" 12288 2048  9 32 "n=9 (first hipblas-side)"
    run "$dev" 12288 2048 16 32 "n=16"

    printf '\n-- workspace variants on the wqkv_z shape --\n' | tee -a $LOG
    run "$dev" 12288 2048 23  0 "no workspace (hipblasSetWorkspace skipped)"
    run "$dev" 12288 2048 23 512 "512 MiB workspace"
    run "$dev" 12288 2048 23  1 "1 MiB workspace"
done < /tmp/devs.log

# if a device failed: backtrace of the C++ exception inside rocBLAS
# (hipblas maps catch(...) -> HIPBLAS_STATUS_INTERNAL_ERROR, so the throw site
# is the interesting frame for the bug report)
if [ -n "$FIRST_FAIL_DEV" ]; then
    printf '\n== gdb catch-throw backtrace (dev%s, wqkv_z shape) ==\n' "$FIRST_FAIL_DEV" | tee -a $LOG
    gdb -batch -ex 'catch throw' -ex 'run' -ex 'bt 40' \
        --args /qwen4/repro-hipblas -d "$FIRST_FAIL_DEV" -m 12288 -k 2048 -n 23 -ws 32 -iter 1 \
        > /test.gdb.log 2>&1
    tail -50 /test.gdb.log | tee -a $LOG
fi

# rocBLAS trace of the wqkv_z shape on the APU (the failing device); the
# selected algorithm/backend lines are the main evidence for the bug report
TRACE_DEV=$(/qwen4/repro-hipblas -l | grep -iE 'gfx1036|Ryzen|APU' | head -1 | cut -d: -f1)
TRACE_DEV=${TRACE_DEV:-0}
printf '\n== rocBLAS trace of the wqkv_z shape on dev%s (ROCBLAS_LAYER=11) ==\n' "$TRACE_DEV" | tee -a $LOG
ROCBLAS_LAYER=11 ROCBLAS_VERBOSE_HIPBLASLT_ERROR=1 \
    /qwen4/repro-hipblas -d "$TRACE_DEV" -m 12288 -k 2048 -n 23 -ws 32 -iter 1 > /test.trace.log 2>&1
rc=$?
tail -40 /test.trace.log | tee -a $LOG
printf 'trace run exit: %d (full trace: /test.trace.log)\n' "$rc" | tee -a $LOG
if [ $rc -ne 0 ]; then
    FAILS=$((FAILS + 1))
fi

printf '\n== summary ==\n' | tee -a $LOG
if [ "$FAILS" -eq 0 ]; then
    echo "all shapes passed on all devices" | tee -a $LOG
else
    echo "$FAILS run(s) FAILED" | tee -a $LOG
fi
[ "$FAILS" -eq 0 ]
