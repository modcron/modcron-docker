#!/bin/bash
# promote.sh stops before it moves anything when its state does not hold the published list of moves. A fake `gh` stands for the release; the check runs before any registry call.
# usage: tests/test-promote-state.sh   (needs bash, python3; nothing is published, nothing is moved)
cd "$(dirname "$0")/.." || exit 1; T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; ok=0; fail=0
mkdir -p $T/bin; cat > $T/bin/gh <<'G'
#!/bin/bash
# fake gh: FAKE_RELEASE=none|unreadable|<file>
case "$1 $2" in
 "release view") [ "$FAKE_RELEASE" = none ] && exit 1; exit 0;;
 "release download") [ "$FAKE_RELEASE" = unreadable ] && exit 1; d=; while [ $# -gt 0 ]; do [ "$1" = -D ] && d=$2; shift; done; cp "$FAKE_RELEASE" "$d/channels.json"; exit 0;;
esac; exit 0
G
chmod +x $T/bin/gh
mv_json() { python3 - "$1" "$2" <<'PY'
import json,sys; n=int(sys.argv[2]); m=[{"channel":"edge","number":"0.3.%d"%(200+i),"at":"2026-12-%02dT00:00:00Z"%(1+i),"kind":"promote"} for i in range(n)]
json.dump({"format":1,"sequence":n,"moves":m},open(sys.argv[1],"w"))
PY
}
row() { # name expect(stop|go) state(none|N|bad) release(none|unreadable|N|odd) [extra option]
  local name=$1 want=$2 st=$3 rel=$4 opt=${5:-}; local S=$T/state-$name; mkdir -p $S; local R=$T/rel-$name.json
  case $st in none) ;; [0-9]*) mv_json $S/channels.json $st;; esac
  case $rel in none|unreadable) FR=$rel;; [0-9]*) mv_json $R $rel; FR=$R;; odd) mv_json $R 3; python3 - $R <<'PY'
import json,sys; d=json.load(open(sys.argv[1])); d["moves"][1]["number"]="0.3.999"; json.dump(d,open(sys.argv[1],"w"))
PY
    FR=$R;; esac
  [ "$st" = odd ] && true
  out=$(PATH=$T/bin:$PATH FAKE_RELEASE=$FR PROMOTE_STATE=$S DRY=1 SKOPEO=false bash ./promote.sh edge 0.3.999 $opt 2>&1); got=go; echo "$out" | grep -q "not moving anything" && got=stop
  if [ "$got" = "$want" ]; then ok=$((ok+1)); echo "ok   $name: $want"; else fail=$((fail+1)); echo "FAIL $name: wanted $want, got $got: $(echo "$out" | head -2 | tr '\n' ' ' | cut -c1-150)"; fi; }
row missing-state-published-exists stop none 5
row state-shorter                  stop 3 5
row state-equal                    go   5 5
row state-longer                   go   6 5
row state-other-history            stop 3 odd
row published-unreadable           stop 3 unreadable
row lookup-fails-state-missing     stop none none
row lookup-fails-state-full        stop 5 none
row first-list-no-release          go   none none --first-list
row first-list-but-list-exists     stop none 5 --first-list
row first-list-empty-list          go   none 0 --first-list
row empty-state-empty-published    go   none 0
echo "rows ok $ok, failed $fail"; [ $fail = 0 ]
