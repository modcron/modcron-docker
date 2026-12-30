#!/bin/bash
# The entry promote.sh writes into the published list of moves (channels.json) has exactly the four fields channel, number, at, kind:
# with and without --reason, for a promote and for a pull-back. The reason text goes into the log only.
# The test runs the python block of promote.sh itself on a copy of a list; nothing is published, nothing is moved.
# usage: tests/test-promote-entry.sh   (needs bash, python3)
cd "$(dirname "$0")/.." || exit 1; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; ok=0; fail=0
awk '/^python3 - "\$STATE\/channels.json"/{f=1;next} f&&/^PY$/{exit} f' promote.sh > $T/block.py
[ -s $T/block.py ] || { echo "FAIL: the python block of promote.sh was not found"; exit 1; }
t() { # name channel number pull reason
  local L=$T/list-$1.json; printf '{"format": 1, "sequence": 1, "moves": [{"channel": "edge", "number": "0.3.1", "at": "2026-12-01T00:00:00Z", "kind": "promote"}]}' > $L
  python3 $T/block.py $L "$2" "$3" "2026-12-30T05:00:00Z" "$4" "$5" || { fail=$((fail+1)); echo "FAIL $1: block failed"; return; }
  python3 - $L "$3" "$4" "$5" <<'PY' && { ok=$((ok+1)); echo "ok   $1"; } || { fail=$((fail+1)); echo "FAIL $1"; }
import json, sys
d = json.load(open(sys.argv[1])); m = d["moves"][-1]
want_kind = "pull-back" if sys.argv[3] == "1" else "promote"
assert d["sequence"] == 2 and len(d["moves"]) == 2, d
assert sorted(m) == ["at", "channel", "kind", "number"], m
assert m["kind"] == want_kind and m["number"] == sys.argv[2], m
assert sys.argv[4] == "" or sys.argv[4] not in json.dumps(d), "the reason text is in the list"
PY
}
t promote-no-reason   latest 26.12.0 0 ""
t promote-with-reason latest 26.12.0 0 "a reason with a name and #123"
t pull-back-no-reason edge   0.3.100 1 ""
t pull-back-reason    edge   0.3.100 1 "pulled back because of a reason text"
echo "rows ok $ok, failed $fail"; [ $fail = 0 ]
