# SPDX-License-Identifier: BSD-3-Clause
"""ONNX export smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/onnx suite (see test.sh).

  * test_onnx_imports    - onnx + onnxruntime + torch.onnx import cleanly
  * test_onnx_roundtrip  - export a small Linear, run it in ORT (CPU)

"""


import io

import torch

from torch import nn


def test_onnx_imports():
    import onnx
    import onnxruntime
    import torch.onnx
    assert onnxruntime.__version__


def test_onnx_roundtrip():
    import numpy as np
    import onnxruntime as ort
    m = nn.Linear(4, 2).eval()
    buf = io.BytesIO()
    with torch.no_grad():
        torch.onnx.export(m, (torch.randn(2, 4),), buf,
                          input_names=["x"], opset_version=17)
    sess = ort.InferenceSession(buf.getvalue(),
                                providers=["CPUExecutionProvider"])
    out = sess.run(None, {"x": np.random.randn(2, 4).astype(np.float32)})[0]
    assert out.shape == (2, 2)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("onnx smoke test OK")
