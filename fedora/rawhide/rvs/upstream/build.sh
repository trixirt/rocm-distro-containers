#!/bin/sh
set -x

cd /RVS

# rvs_os_helper.sh: shebang is on line 25 after the license block; kernel only
# honors line 1, so execute_process() fails with 'exec format error'
sed -i '1i #!/bin/sh' rvs_os_helper.sh

# RVSPackagedRpath.cmake: fix the find_program HINT and the libomp RUNPATH dirs
# (hardcoded /opt/rocm and ${ROCM_PATH}/lib/llvm) for the Fedora layout
sed -i -e 's@"${ROCM_PATH}/lib/llvm/bin"@"/usr/lib64/rocm/llvm/bin"@' \
       -e 's@/opt/rocm/core-${ROCM_MAJOR_VERSION}/lib/llvm@/usr/lib64/rocm/llvm@g' \
       -e 's@/opt/rocm/lib/llvm@/usr/lib64/rocm/llvm@g' \
       cmake_modules/RVSPackagedRpath.cmake
grep -n lib64 cmake_modules/RVSPackagedRpath.cmake

# lib64 vs lib (https://github.com/ROCm/ROCmValidationSuite/issues/985):
# HSA_LIB_DIR/ROCR_LIB_DIR and friends are computed as <pkg>/lib, but on
# Fedora the runtime lives in /usr/lib64; the pebb/peqt/pbqt...
# 'EXISTS ${ROCR_LIB_DIR}/libhsa-runtime64.so' checks otherwise RETURN()
sed -i -e 's@HSA_PATH}/lib@HSA_PATH}/lib64@' CMakeLists.txt
sed -i -e 's@ROCBLAS_INC_DIR}/../lib@ROCBLAS_INC_DIR}/../lib64@' CMakeLists.txt
sed -i -e 's@HIPBLASLT_INC_DIR}/../lib@HIPBLASLT_INC_DIR}/../lib64@' CMakeLists.txt
sed -i -e 's@hiprand_INCLUDE_DIR}/../lib@hiprand_INCLUDE_DIR}/../lib64@' CMakeLists.txt
sed -i -e 's@rocrand_INCLUDE_DIR}/../lib@rocrand_INCLUDE_DIR}/../lib64@' CMakeLists.txt

# Use the host libgomp OpenMP runtime instead of ROCm's libomp:
# mxDataGenerator's DataGenerator.hpp (included by rvslib/src/rvs_blas.cpp)
# calls omp_get_thread_num() directly, so an OpenMP runtime must be linked --
# stripping -fopenmp fails the bin/rvs link with 'undefined reference:
# omp_get_thread_num'. libgomp.so.1 lives in /usr/lib64 (always resolvable),
# so this avoids the libomp per-target-dir RPATH handling entirely.
sed -i 's/-fopenmp/-fopenmp=libgomp/g' rvslib/CMakeLists.txt rvs/CMakeLists.txt rvs/tests.cmake gpup.so/tests.cmake

if [ -d build ]; then
    rm -rf build
fi
mkdir build
cd build
prefix=${PWD}/install
cmake -G Ninja .. \
  -DCMAKE_BUILD_TYPE=RelWithDebInfo \
  -DCMAKE_C_COMPILER=/usr/lib64/rocm/llvm/bin/amdclang \
  -DCMAKE_CXX_COMPILER=/usr/lib64/rocm/llvm/bin/amdclang++ \
  -DCMAKE_INSTALL_LIBDIR=lib64 \
  -DCMAKE_INSTALL_PREFIX=${prefix} \
  -DCPACK_PACKAGING_INSTALL_PREFIX=${prefix} \
  -DROCM_PATH=/usr \
  -DHIP_PLATFORM=amd \
  -DRVS_BUILD_TESTS=FALSE

if [ -f build.ninja ]; then
    ninja
    if [ $? = 0 ]; then
	ninja install

	# installed layout
	ls -la ${prefix}/bin
	ls -la ${prefix}/lib64 ${prefix}/lib64/rvs
	ls ${prefix}/share/rocm-validation-suite/conf | head

	export LD_LIBRARY_PATH=${prefix}/lib64
	
	# sanity: no unresolved libs in the installed artifacts
	ldd ${prefix}/bin/rvs ${prefix}/lib64/librvslib.so.* ${prefix}/lib64/rvs/*.so 2>/dev/null \
	    | grep -i "not found" && exit 1 || true

	${prefix}/bin/rvs -v
	${prefix}/bin/rvs -c ${prefix}/share/rocm-validation-suite/conf/rvs.conf

    fi
fi


