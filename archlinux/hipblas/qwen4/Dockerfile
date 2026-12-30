FROM archlinux:latest

RUN yes | pacman -Syu
RUN pacman -Syu --noconfirm retry

RUN retry -d 1200 -j 600 -t 100 -- pacman -Syu --noconfirm base-devel

RUN retry -d 1200 -j 600 -t 100 -- pacman -Syu --noconfirm \
 hipblas \
 rocblas \
 rocminfo

RUN retry -d 1200 -j 600 -t 100 -- pacman -Syu --noconfirm \
 rocm-toolchain 

# Minimal repro for the qwen4exp (Qwen4 35B A3B) F32 hipblasSgemm INTERNAL_ERROR
# hit through ollama/llama.cpp on gfx1100; see test.sh for the shape matrix.
COPY repro-hipblas-sgemm.cpp test.sh /qwen4/
WORKDIR /qwen4
RUN chmod +x /qwen4/test.sh

CMD ["bash", "/qwen4/test.sh"]
# CMD ["bash"]
