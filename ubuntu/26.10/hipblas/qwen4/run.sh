#!/bin/sh
# run on the gfx1100 (Ryzen 9 7950X3D) host with docker + /dev/kfd + /dev/dri

rm -rf output
mkdir output

docker build -t qwen4 . 2>&1 | tee output/docker-build.log
# no HIP_VISIBLE_DEVICES: the test needs every GPU (the gfx1036 APU is the
# failing target, the gfx1100 W7900 the control)
CID=$(docker run --device /dev/kfd --device /dev/dri -d qwen4)
RC=$(docker wait ${CID})
docker logs ${CID} > output/docker-run.log
docker cp ${CID}:/test.log output/
docker cp ${CID}:/test.trace.log output/ 2>/dev/null || true
docker cp ${CID}:/test.gdb.log output/ 2>/dev/null || true
docker rm -f ${CID}

echo "container exit: ${RC} (0 = all shapes ok, 1 = at least one failed)"
[ "${RC}" -eq 0 ]
