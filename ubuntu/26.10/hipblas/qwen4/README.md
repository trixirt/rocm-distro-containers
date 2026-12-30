# qwen4 / hipBLAS gfx10-3-generic regression test (ROCm 10.2)

Minimal reproduction of an ollama crash on the 7950X3D APU (gfx1036 iGPU):
`hipblasSgemm(T,N)` F32 returns `HIPBLAS_STATUS_INTERNAL_ERROR` when rocBLAS is
built with the `gfx10-3-generic` family target, while an exact-`gfx1036`
rocBLAS build passes the identical shapes on the same hardware.

## What this is

A `fedora:rawhide` container that installs the stock `hipblas-devel` +
`rocblas-devel` (10.2) and runs `repro-hipblas-sgemm.cpp` — a ggml-faithful
call sequence (handle → `hipblasSetMathMode(0)` → stream → 32 MiB workspace →
`hipblasSgemm(T,N)`) — over the qwen4-exp F32 projection shapes
(`wqkv_z {2048 x 12288}`, `ssm_out {2048 x 4096}`, `output {2048 x 8192}`,
moe gate, beta/alpha; token counts n = 8/9/16/23) plus workspace-size
controls, on **every** visible device (W7900 gfx1100 + APU gfx1036). It also
dumps:

- environment info (rpm versions, rocminfo, arch tokens embedded in the
  installed librocblas, compile line),
- a `gdb catch throw` backtrace of the first failing device (`test.gdb.log`),
- a `ROCBLAS_LAYER=11` trace of the wqkv_z shape on the failing device
  (`test.trace.log`): backend (`rocblas_gemm_tensile_backend`), selected
  algorithm id, and rocBLAS's own one-line `rocblas-bench` repro.

Exit code: 0 = all pass, 1 = at least one failure.

## Run

On a machine with the APU (gfx1036) and the matching ROCm 10.2 packages:

    ./run.sh

Artifacts land in `output/`: `test.log`, `test.trace.log`, `test.gdb.log`,
`docker-build.log`, `docker-run.log`.

## Expected with the broken (gfx10-3-generic) rocBLAS

- W7900 (gfx1100): all shapes PASS.
- APU (gfx1036): every shape FAILS with
  `hipblasSgemm iter 0 -> HIPBLAS_STATUS_INTERNAL_ERROR (status 6)`
  (exit 3), independent of m/n/workspace size.

## Expected with the fixed (exact gfx1036) rocBLAS

All shapes PASS on both devices.

## For the AMD bug report

Include: this directory (Dockerfile, test.sh, run.sh, repro source) +
`output/test.log` + `output/test.trace.log` (+ `test.gdb.log`). Key facts:

- Packages: `hipblas-10.2.0-1.fc46`, `rocblas-10.2.0-2.fc46`, rocm-core 10.2.
- Hardware: 7950X3D APU iGPU gfx1036 (RDNA2), 64 GiB UMA (NO_VMM);
  control dGPU W7900 gfx1100 passes everything.
- rocBLAS built with `gfx10-3-generic` (base ISA gfx1030) fails; rocBLAS
  rebuilt with exact `gfx1036` passes the same shapes.
- The failing path is the classic Tensile backend (`rocblas_gemm_tensile_backend`),
  F32, transa=T transb=N; the trace contains the selected algorithm id and a
  self-contained `rocblas-bench` repro line.
- The same `gfx10-3-generic` ISA is fine for non-Tensile kernels on this APU
  (ggml-hip from the ollama build runs qwen3.8 correctly).

The `rocblas-bench` line from the trace (run with the exact-gfx1036 build as
well, to compare selected algorithm ids) is the fastest way for AMD to
bisect: same algorithm under generic ISA vs exact ISA, or a different
selection under the generic build.
