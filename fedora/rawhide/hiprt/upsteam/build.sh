#!/bin/sh
set -x

# Container rocm layout is /opt/rocm (mock uses /usr via %{_prefix})
export HIP_PATH=$(hipconfig -p)
export PATH="/usr/lib64/rocm/llvm/bin:$PATH"

# Parallel device-compile jobs for the PRECOMPILE step (upstream default: 15).
# If the mock failure was resource-related, reproduce with the default, then
# retry with:  docker run --env JOBS=1 ...
JOBS=${JOBS:-15}

cd /HIPRT

# ---- spec %prep equivalents ----
rm -rf contrib/easy-encryption/bin contrib/Orochi/contrib/bin
# no shebang; CMake >= 4.4 execute_process no longer runs it (Kernels.h never generated)
sed -i '1i #!/bin/sh' tools/bakeKernel.sh
patch -p1 < /0001-hiprt-soversion.patch
# 3.2: kernel install path hardcoded to dist/bin/Release; no Release->RelWithDebInfo rewrite
sed -i -e "s@clangpath = hipSdkPathFromArgument@clangpath = '/usr/lib64/rocm/llvm'@" \
  scripts/bitcodes/precompile_bitcode.py
sed -i -e 's@HIPRT_SO_VERSION@3.2.0@' CMakeLists.txt
sed -i -e 's@install(TARGETS ${HIPRT_NAME} DESTINATION bin)@install(TARGETS ${HIPRT_NAME} DESTINATION lib64)@' CMakeLists.txt
sed -i -e 's@-fvisibility=hidden@-fvisibility=default@' CMakeLists.txt
# parallel_jobs = 15  (compile.py:106, precompile_bitcode.py:116)
sed -i -e "s@parallel_jobs = 15@parallel_jobs = $JOBS@" \
  scripts/bitcodes/compile.py scripts/bitcodes/precompile_bitcode.py

# ---- spec %build (in-source, as the spec builds) ----
cmake . \
  -G Ninja \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_C_COMPILER=/usr/lib64/rocm/llvm/bin/amdclang \
  -DCMAKE_CXX_COMPILER=/usr/lib64/rocm/llvm/bin/amdclang++ \
  -DBAKE_KERNEL=OFF \
  -DBITCODE=ON \
  -DFORCE_DISABLE_CUDA=ON \
  -DNO_ENCRYPT=ON \
  -DNO_UNITTEST=ON \
  -DPRECOMPILE=ON \
  -DHIP_PATH=$HIP_PATH

ninja

ls -la dist/bin/Release/ dist/bin/RelWithDebInfo/
