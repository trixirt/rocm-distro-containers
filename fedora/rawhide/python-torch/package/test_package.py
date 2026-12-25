# SPDX-License-Identifier: BSD-3-Clause
"""torch.package (serialization) smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/package suite (see test.sh).

  * test_package_roundtrip - save + load a small module via PackageImporter

"""


import tempfile

import torch

from torch import nn
from torch.package import PackageImporter


def test_package_roundtrip():
    m = nn.Linear(4, 2)
    with tempfile.TemporaryDirectory() as d:
        p = d + "/m.pt"
        imp = PackageImporter.init_save_to_disk_only(p)
        imp.save(m, "model")
        imp2 = PackageImporter(p)
        m2 = imp2.load_persistent("model")
    out = m2(torch.randn(2, 4))
    assert out.shape == (2, 2)


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("package smoke test OK")
