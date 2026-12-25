# SPDX-License-Identifier: BSD-3-Clause
"""torch.distributions smoke test.

Small, self-contained pytest file (style of the python-triton backend
smoke series): CPU-only safe unless noted. Will be copied back into the
python-torch package as a SourceNN smoke test run from %check. In the
docker lane these smoke tests GATE the full run of the upstream
test/distributions suite (see test.sh).

  * test_normal_sample_logprob - sample + log_prob on a small Normal

"""


import torch


def test_normal_sample_logprob():
    from torch.distributions import Normal
    n = Normal(torch.zeros(4), torch.ones(4))
    s = n.sample((8,))
    assert s.shape == (8, 4)
    assert torch.isfinite(n.log_prob(s)).all()


if __name__ == "__main__":
    for t in [v for k, v in sorted(globals().items()) if k.startswith("test_") and callable(v)]:
        t()
    print("distributions smoke test OK")
