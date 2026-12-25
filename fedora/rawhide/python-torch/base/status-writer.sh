# status-writer.sh — emit /status.json for a test family, reliably.
#
# Source this from a family's test.sh EARLY (before the smoke test), and it
# installs an EXIT trap so /status.json is ALWAYS written -- even when the run
# dies in the smoke/collect phase (before the pytest) and the container still
# exits 0. That is the whole point: the container rc is not a pass signal, and
# a smoke-phase crash must not be masked as PASS.
#
#   source "$(dirname "$0")/../base/status-writer.sh" "nn"
#
# Args:
#   $1  family name (e.g. "nn"). Used for the "family" field in status.json.
#
# The writer keys off:
#   - FAMILY_GATE_RC      (default 1=FAIL; the family should update it as the
#                          run progresses, e.g. after the gate decision)
#   - /results.xml        (the JUnit XML from pytest -- authoritative when present)
#   - /test.log           (fallback: scrape the pytest summary line)
#
# It never changes the exit code -- it only writes the file. The family's own
# `exit $GATE_RC` still controls the container rc (a separate concern we are
# deliberately not coupling to right now).

# --- set up the EXIT trap (idempotent: only installs once) -------------------
if [ -z "${__STATUS_WRITER_INSTALLED:-}" ]; then
    FAMILY_GATE_RC=${FAMILY_GATE_RC:-1}
    FAMILY_PYTEST_RC=${FAMILY_PYTEST_RC:-1}
    SW_FAMILY="${1:-$(basename "$(pwd)")}"

    sw_write() {
        export FAMILY_GATE_RC FAMILY_PYTEST_RC SW_FAMILY
        python3 - /status.json <<'PY' 2>>/test.log || echo "status.json write failed" >>/test.log
import json, os, sys
try:
    import xml.etree.ElementTree as ET
except ImportError:
    ET = None
out_path = sys.argv[1]
family = os.environ.get('SW_FAMILY', os.path.basename(os.getcwd()))
src = "junitxml"
if ET is not None and os.path.exists('/results.xml'):
    root = ET.parse('/results.xml').getroot()
    ts = root if root.tag == 'testsuite' else (root.find('testsuite') or root)
    def _i(k): return int(ts.get(k, 0) or 0)
    counts = {"passed": _i('tests') - _i('failures') - _i('errors') - _i('skipped'),
              "failed": _i('failures'), "error": _i('errors'), "skipped": _i('skipped')}
    counts = {k: max(0, v) for k, v in counts.items()}
else:
    import re
    try:
        log = open('/test.log').read()
    except OSError:
        log = ""
    m = re.search(r'=\s*((?:\d+\s+\w+[ ,]*)*)in [0-9.]+s\s*=', log)
    c = {w: int(n) for n, w in re.findall(r'(\d+)\s+(failed|passed|skipped|deselected|error)', m.group(1))} if m else {}
    counts = {"passed": c.get("passed", 0), "failed": c.get("failed", 0),
              "skipped": c.get("skipped", 0), "deselected": c.get("deselected", 0),
              "error": c.get("error", 0)}
    src = "log"
gate_rc = int(os.environ.get('FAMILY_GATE_RC', '1'))
out = {
    "family":     family,
    "status":     "PASS" if gate_rc == 0 else "FAIL",
    "passed":     counts.get("passed", 0),
    "failed":     counts.get("failed", 0),
    "skipped":    counts.get("skipped", 0),
    "deselected": counts.get("deselected", 0),
    "error":      counts.get("error", 0),
    "pytest_rc":  os.environ.get('FAMILY_PYTEST_RC', 'unknown'),
    "gate_rc":    gate_rc,
    "source":     src,
    "junitxml":   os.path.exists('/results.xml'),
    "timestamp":  __import__('datetime').datetime.utcnow().strftime('%FT%TZ'),
}
try:
    with open(out_path, 'w') as f:
        json.dump(out, f, indent=2)
    print("status.json:", json.dumps(out))
except Exception as e:
    print("status.json write error:", e)
PY
    }

    trap sw_write EXIT
    __STATUS_WRITER_INSTALLED=1
    export __STATUS_WRITER_INSTALLED
fi
