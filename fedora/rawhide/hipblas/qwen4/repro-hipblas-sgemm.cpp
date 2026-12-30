// Minimal repro for the ollama/llama.cpp Qwen4-35B-A3B crash (ROCm 10.2):
//
//   ggml-cuda.cu:115: ROCm error: CUBLAS_STATUS_INTERNAL_ERROR
//     in ggml_cuda_mul_mat_cublas_impl (mm.cu:237): hipblasSgemm(OP_T, OP_N, ...)
//
// Failing device: the 7950X3D iGPU = gfx1036 APU agent (64 GiB shared, NO_VMM).
// Control: the gfx1100 (Radeon Pro W7900) dGPU passes the same shapes.
//
// This mimics the ggml (llama.cpp b13448, HIP build) hipBLAS usage exactly:
//   - handle setup order (ggml-cuda/common-context.cuh:256-271):
//       hipblasCreate -> hipblasSetMathMode(0) -> hipblasSetStream -> hipblasSetWorkspace(32 MiB)
//     (ggml's HIP shim maps CUBLAS_TF32_TENSOR_OP_MATH to 0 == HIPBLAS_DEFAULT_MATH,
//      vendors/hip.h:22, so the math-mode call is a no-op)
//   - the F32 single-batch branch of ggml-cuda/mm.cu (line ~225-231):
//       hipblasSgemm(h, HIPBLAS_OP_T, HIPBLAS_OP_N, m, n, k,
//                    &alpha_host, A, lda, B, ldb, &beta_host, C, ldc)
//     column-major, host pointer mode (never changed by ggml-hip):
//       A = weights, stored [k rows x m cols], lda = k
//       B = input,   stored [k rows x n cols], ldb = k
//       C = output,  stored [m rows x n cols], ldc = m
//     alpha = 1.0f, beta = 0.0f (host)
//
// Default shape = the first F32 projection of a qwen4exp recurrent block
// (wqkv_z: {2048 x 12288}) with a 23-token prompt (n = 23):
//   m = 12288, n = 23, k = 2048
//
// Build on the ROCm 10.2 machine (-D__HIP_PLATFORM_AMD__ is what hipcc normally defines):
//   g++ -O2 -std=c++17 -D__HIP_PLATFORM_AMD__ -o repro-hipblas repro-hipblas-sgemm.cpp -lhipblas -lrocblas -lamdhip64
// Run:
//   ./repro-hipblas                                  # default wqkv_z shape
//   ./repro-hipblas -m 4096 -k 2048 -n 23            # ssm_out shape
//   ./repro-hipblas -ws 0                            # without hipblasSetWorkspace
//   ROCBLAS_LAYER=11 ROCBLAS_VERBOSE_HIPBLASLT_ERROR=1 ./repro-hipblas
//     (1=trace 2=bench 4=profile 8=internal; prints the exact call + selected algo)
//
// Exit codes: 0 ok, 2 usage/hip-setup error, 3 hipblasSgemm returned an error
// status, 4 asynchronous failure on stream sync, 5 output sanity check failed.

#include <hip/hip_runtime.h>
#include <hipblas/hipblas.h>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

#define HIP_CHECK(x)                                                                                               \
    do                                                                                                             \
    {                                                                                                              \
        hipError_t e_ = (x);                                                                                       \
        if(e_ != hipSuccess)                                                                                       \
        {                                                                                                          \
            std::fprintf(stderr, "HIP error in %s (%s:%d): %s\n", #x, __FILE__, __LINE__, hipGetErrorString(e_));  \
            std::exit(2);                                                                                          \
        }                                                                                                          \
    } while(0)

// teardown: report but do not fail the repro's exit status
#define HIP_TEARDOWN(x)                                                                                            \
    do                                                                                                             \
    {                                                                                                              \
        hipError_t e_ = (x);                                                                                       \
        if(e_ != hipSuccess)                                                                                       \
            std::fprintf(stderr, "teardown: %s failed: %s\n", #x, hipGetErrorString(e_));                          \
    } while(0)

namespace
{
    struct Args
    {
        int   m     = 12288;
        int   n     = 23;
        int   k     = 2048;
        int   lda   = -1; // default: k
        int   ldb   = -1; // default: k
        int   ldc   = -1; // default: m
        int   ws_mib = 32; // MiB; 0 = do not call hipblasSetWorkspace (ggml always sets 32)
        float alpha   = 1.0f;
        float beta    = 0.0f;
        int   iter    = 3;
        char  ta      = 'T';
        char  tb      = 'N';
        int   dev     = 0;
    };

    void list_devices()
    {
        int count = 0;
        HIP_CHECK(hipGetDeviceCount(&count));
        for(int i = 0; i < count; ++i)
        {
            hipDeviceProp_t p;
            HIP_CHECK(hipGetDeviceProperties(&p, i));
            std::printf("%d: %s (gcnArchName=%s, %d CUs)\n", i, p.name, p.gcnArchName, p.multiProcessorCount);
        }
    }

    void usage(const char * prog)
    {
        std::fprintf(stderr,
            "usage: %s [-m M] [-n N] [-k K] [-lda L] [-ldb L] [-ldc L] [-ws MIB] "
            "[-alpha F] [-beta F] [-iter I] [-ta T|N|C] [-tb T|N|C] [-d DEV] [-l]\n"
            "default: -m 12288 -n 23 -k 2048 -lda k -ldb k -ldc m -ws 32 (wqkv_z, 23-token prompt)\n"
            "-l lists devices (one per line: 'idx: name (gcnArchName=..., N CUs)')\n",
            prog);
    }

    std::vector<float> make_data(size_t count, unsigned seed)
    {
        std::vector<float> v(count);
        uint64_t s = seed ? seed : 0x9E3779B97F4A7C15ull;
        for(size_t i = 0; i < count; ++i)
        {
            s = s * 6364136223846793005ull + 1442695040888963407ull; // LCG, deterministic
            float x = float((s >> 40) & 0xFFFFFF) / float(0xFFFFFF) * 2.0f - 1.0f; // [-1, 1)
            v[i]    = x * 0.01f;
        }
        return v;
    }

    hipblasOperation_t op_of(char c)
    {
        switch(c)
        {
            case 'T': case 't': return HIPBLAS_OP_T;
            case 'C': case 'c': return HIPBLAS_OP_C;
            default:            return HIPBLAS_OP_N;
        }
    }
}

int main(int argc, char ** argv)
{
    Args a;
    for(int i = 1; i < argc; ++i)
    {
        std::string s = argv[i];
        auto next = [&](const char * name) -> std::string
        {
            if(i + 1 >= argc)
            {
                std::fprintf(stderr, "missing value for %s\n", name);
                std::exit(2);
            }
            return argv[++i];
        };
        if(s == "-m")            a.m      = std::stoi(next("-m"));
        else if(s == "-n")       a.n      = std::stoi(next("-n"));
        else if(s == "-k")       a.k      = std::stoi(next("-k"));
        else if(s == "-lda")     a.lda    = std::stoi(next("-lda"));
        else if(s == "-ldb")     a.ldb    = std::stoi(next("-ldb"));
        else if(s == "-ldc")     a.ldc    = std::stoi(next("-ldc"));
        else if(s == "-ws")      a.ws_mib = std::stoi(next("-ws"));
        else if(s == "-alpha")   a.alpha  = std::stof(next("-alpha"));
        else if(s == "-beta")    a.beta   = std::stof(next("-beta"));
        else if(s == "-iter")    a.iter   = std::stoi(next("-iter"));
        else if(s == "-ta")      a.ta     = next("-ta")[0];
        else if(s == "-tb")      a.tb     = next("-tb")[0];
        else if(s == "-d")       a.dev    = std::stoi(next("-d"));
        else if(s == "-l" || s == "--list")
        {
            list_devices();
            return 0;
        }
        else if(s == "-h" || s == "--help")
        {
            usage(argv[0]);
            return 0;
        }
        else
        {
            std::fprintf(stderr, "unknown argument: %s\n", s.c_str());
            usage(argv[0]);
            return 2;
        }
    }
    if(a.lda < 0) a.lda = a.k;
    if(a.ldb < 0) a.ldb = a.k;
    if(a.ldc < 0) a.ldc = a.m;
    if(a.m <= 0 || a.n <= 0 || a.k < 0)
    {
        std::fprintf(stderr, "bad dimensions m=%d n=%d k=%d\n", a.m, a.n, a.k);
        return 2;
    }

    // --- device info (for the bug report) ---
    int device = a.dev;
    int ndev   = 0;
    HIP_CHECK(hipGetDeviceCount(&ndev));
    if(device < 0 || device >= ndev)
    {
        std::fprintf(stderr, "device %d out of range (0..%d)\n", device, ndev - 1);
        return 2;
    }
    HIP_CHECK(hipSetDevice(device));
    hipDeviceProp_t prop;
    HIP_CHECK(hipGetDeviceProperties(&prop, device));
    std::printf("device: %s (gcnArchName=%s, %d CUs)\n", prop.name, prop.gcnArchName, prop.multiProcessorCount);

    // --- ggml-faithful handle setup ---
    hipblasHandle_t h;
    hipblasStatus_t st = hipblasCreate(&h);
    if(st != HIPBLAS_STATUS_SUCCESS)
    {
        std::fprintf(stderr, "hipblasCreate failed: %s\n", hipblasStatusToString(st));
        return 3;
    }
    // ggml: cublasSetMathMode(h, CUBLAS_TF32_TENSOR_OP_MATH) == hipblasSetMathMode(h, 0) on HIP
    st = hipblasSetMathMode(h, HIPBLAS_DEFAULT_MATH);
    if(st != HIPBLAS_STATUS_SUCCESS)
    {
        std::fprintf(stderr, "hipblasSetMathMode failed: %s\n", hipblasStatusToString(st));
        return 3;
    }
    hipStream_t stream;
    HIP_CHECK(hipStreamCreate(&stream));
    st = hipblasSetStream(h, stream);
    if(st != HIPBLAS_STATUS_SUCCESS)
    {
        std::fprintf(stderr, "hipblasSetStream failed: %s\n", hipblasStatusToString(st));
        return 3;
    }
    void * ws = nullptr;
    if(a.ws_mib > 0)
    {
        size_t ws_bytes = size_t(a.ws_mib) * 1024 * 1024;
        HIP_CHECK(hipMalloc(&ws, ws_bytes));
        st = hipblasSetWorkspace(h, ws, ws_bytes);
        if(st != HIPBLAS_STATUS_SUCCESS)
        {
            std::fprintf(stderr, "hipblasSetWorkspace(%zu) failed: %s\n", ws_bytes, hipblasStatusToString(st));
            return 3;
        }
    }

    // --- buffers: A [k x m] lda, B [k x n] ldb, C [m x n] ldc (column-major) ---
    size_t na = size_t(a.lda) * a.m;
    size_t nb = size_t(a.ldb) * a.n;
    size_t nc = size_t(a.ldc) * a.n;
    std::vector<float> ha = make_data(na, 1);
    std::vector<float> hb = make_data(nb, 2);
    std::vector<float> hc(nc, 0.0f);
    float * dA = nullptr; float * dB = nullptr; float * dC = nullptr;
    HIP_CHECK(hipMalloc(&dA, na * sizeof(float)));
    HIP_CHECK(hipMalloc(&dB, nb * sizeof(float)));
    HIP_CHECK(hipMalloc(&dC, nc * sizeof(float)));
    HIP_CHECK(hipMemcpy(dA, ha.data(), na * sizeof(float), hipMemcpyHostToDevice));
    HIP_CHECK(hipMemcpy(dB, hb.data(), nb * sizeof(float), hipMemcpyHostToDevice));
    HIP_CHECK(hipMemcpy(dC, hc.data(), nc * sizeof(float), hipMemcpyHostToDevice));

    hipblasOperation_t opa = op_of(a.ta);
    hipblasOperation_t opb = op_of(a.tb);

    std::printf("hipblasSgemm(opA=%c opB=%c m=%d n=%d k=%d lda=%d ldb=%d ldc=%d) "
                "alpha=%g beta=%g workspace=%dMiB iter=%d\n",
                a.ta, a.tb, a.m, a.n, a.k, a.lda, a.ldb, a.ldc, a.alpha, a.beta, a.ws_mib, a.iter);

    // --- the call, exactly as ggml_cuda_mul_mat_cublas_impl issues it ---
    for(int it = 0; it < a.iter; ++it)
    {
        st = hipblasSgemm(h, opa, opb, a.m, a.n, a.k, &a.alpha, dA, a.lda, dB, a.ldb, &a.beta, dC, a.ldc);
        if(st != HIPBLAS_STATUS_SUCCESS)
        {
            std::fprintf(stderr, "FAIL: hipblasSgemm iter %d -> %s (status %d)\n",
                         it, hipblasStatusToString(st), int(st));
            return 3;
        }
        hipError_t e = hipStreamSynchronize(stream);
        if(e != hipSuccess)
        {
            std::fprintf(stderr, "FAIL: async error after hipblasSgemm iter %d: %s\n", it, hipGetErrorString(e));
            return 4;
        }
    }

    // --- sanity: first row of C should be small finite values, not NaN/Inf/garbage ---
    std::vector<float> head(std::min<size_t>(a.n, 8));
    HIP_CHECK(hipMemcpy(head.data(), dC, head.size() * sizeof(float), hipMemcpyDeviceToHost));
    bool ok = true;
    for(float x : head)
    {
        if(!std::isfinite(x) || std::fabs(x) > 1e3f)
            ok = false;
    }
    if(!ok)
    {
        std::fprintf(stderr, "FAIL: output not sane: ");
        for(float x : head)
            std::fprintf(stderr, "%.6g ", x);
        std::fprintf(stderr, "\n");
        return 5;
    }

    std::printf("OK: all %d iterations succeeded; C[0..%zu) = ", a.iter, head.size());
    for(float x : head)
        std::printf("%.6g ", x);
    std::printf("\n");

    HIP_TEARDOWN(hipFree(dA));
    HIP_TEARDOWN(hipFree(dB));
    HIP_TEARDOWN(hipFree(dC));
    HIP_TEARDOWN(hipFree(ws));
    if(hipblasDestroy(h) != HIPBLAS_STATUS_SUCCESS)
        std::fprintf(stderr, "teardown: hipblasDestroy failed\n");
    HIP_TEARDOWN(hipStreamDestroy(stream));
    return 0;
}
