FROM fedora:rawhide

RUN dnf update -y

RUN dnf install -y \
 gcc-c++ \
 gdb \
 rocm-hip-devel \
 hipblas-devel \
 rocblas-devel \
 rocminfo

# Minimal repro for the qwen4exp (Qwen4 35B A3B) F32 hipblasSgemm INTERNAL_ERROR
# hit through ollama/llama.cpp on gfx1100; see test.sh for the shape matrix.
COPY repro-hipblas-sgemm.cpp test.sh /qwen4/
WORKDIR /qwen4
RUN chmod +x /qwen4/test.sh
RUN g++ -O2 -std=c++17 -D__HIP_PLATFORM_AMD__ -o /qwen4/repro-hipblas \
        /qwen4/repro-hipblas-sgemm.cpp -lhipblas -lrocblas -lamdhip64

CMD ["bash", "/qwen4/test.sh"]
# CMD ["bash"]
