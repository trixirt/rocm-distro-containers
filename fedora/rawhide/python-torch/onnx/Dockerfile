# Thin onnx test image on top of the shared torch-test-base (which has the
# python3-torch install + the staged test/ source tree + the pytest plugins).
# onnx/run.sh builds the base first if it is missing or older than 2 days.
FROM torch-test-base

# onnx needs the onnx + onnxruntime packages (not in the shared base -- numpy is).
RUN dnf install -y python3-onnx python3-onnxruntime

COPY test_onnx.py /
COPY test.sh /

CMD ["/test.sh"]
