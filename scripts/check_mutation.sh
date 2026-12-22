#!/usr/bin/env bash
# The negative control passes only when a numerical mismatch reaches the checker.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
vip="${HW_VERIFICATION_ROOT:-$root/../hw-verification-suite}"
testdir=$(mktemp -d "${TMPDIR:-/tmp}/lif-negative.XXXXXXXX")
trap 'rm -rf -- "$testdir"' EXIT
cp -R "$root/rtl" "$root/tests" "$root/scripts" "$testdir/"
python3 - "$testdir/rtl/lif_neuron.v" <<'PY'
from pathlib import Path
import sys

source = Path(sys.argv[1])
rtl = source.read_text()
reset = "assign v_after_reset = v_next - v_thresh_ext;"
if rtl.count(reset) != 1:
    raise SystemExit("expected exactly one subtractive reset")
source.write_text(rtl.replace(reset, reset[:-1] + " + 1;"))
PY
log="$testdir/mutation.log"
if bash "$vip/scripts/run-profile.sh" lif "$testdir" 4 > "$log" 2>&1; then
    echo "corrupted membrane passed unexpectedly" >&2
    exit 1
fi
if ! grep -m1 'spikes, refractory, membrane expected' "$log" ||
   ! grep -m1 -E 'Scoreboard detected [1-9][0-9]* golden model mismatches' "$log"; then
    tail -30 "$log" >&2
    echo "negative control failed for an unrelated reason" >&2
    exit 1
fi
echo "PASS: one-count membrane fault was detected"
