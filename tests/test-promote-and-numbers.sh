#!/bin/bash
# Tests promote.sh against a fake skopeo and take-number.sh against local bare repos (no registry, no GitHub). Prints PASS or the first failure.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; FAILS=0
ok() { if [ "$1" = 0 ]; then echo "ok   $2"; else echo "FAIL $2"; FAILS=$((FAILS+1)); fi; }
# --- take-number: six at once get six different numbers, none twice
git init -q --bare "$T/remote.git"; git init -q "$T/src"; ( cd "$T/src" && git commit -q --allow-empty -m x && git remote add o "$T/remote.git" && git push -q o HEAD:refs/heads/next )
C=$(git -C "$T/src" rev-parse HEAD)
export NUMBERS_REMOTE=$T/remote.git NUMBERS_NS=refs/numbers-test NUMBERS_CACHE=$T/cache.git
for i in 1 2 3 4 5 6; do "$HERE/take-number.sh" "$C" >"$T/n$i" 2>/dev/null & done; wait
[ "$(cat "$T"/n? | sort -u | wc -l)" = 6 ]; ok $? "six callers, six different numbers"
[ "$(cat "$T"/n? | sort -V | head -1)" = 0.3.200 ]; ok $? "the first number is 0.3.200"
unset NUMBERS_REMOTE NUMBERS_NS NUMBERS_CACHE
# --- promote
mkdir "$T/fx"; mk() { echo "{\"manifests\":[$(for a in $3; do printf '{"platform":{"architecture":"%s"}},' $a; done | sed 's/,$//')]}" > "$T/fx/$1.raw"
  echo "{\"Labels\":{\"org.opencontainers.image.version\":\"$2\",\"com.modcron.core.revision\":\"unknown\"}}" > "$T/fx/$1.labels"; echo "sha256:$1" > "$T/fx/$1.digest"; }
mk 0.3.200 0.3.200 "amd64"; mk 0.3.201 0.3.201 "amd64"; mk 0.3.202 0.3.202 "amd64 arm64"; mk 0.3.203 bad "amd64 arm64"
P() { env FX="$T/fx" SKOPEO="$HERE/tests/fake-skopeo.sh" PROMOTE_STATE="$T/state" "$HERE/promote.sh" "$@" 2>&1; }
P bleeding 0.3.201 | grep -q '|bleeding|0.3.201|'; ok $? "bleeding moves to 0.3.201"
P bleeding 0.3.200 | grep -q "only moves up"; ok $? "bleeding refuses a lower number"
P bleeding 0.3.201 | grep -q "at 0.3.201 already"; ok $? "the same number is a no-op"
P edge 0.3.201 | grep -q "amd64 and arm64"; ok $? "edge refuses an amd64-only build"
P edge 0.3.202 | grep -q "known-issues/0.3.202.txt is missing"; ok $? "edge refuses a number without a known-issues file"
P edge 0.3.203 | grep -q "mistagged"; ok $? "a mistagged image is refused"
P latest 0.3.202 | grep -q "known-issues/0.3.202.txt is missing"; ok $? "latest (0.x) is allowed in principle but needs the known-issues file like edge"
P --pull-back bleeding 0.3.200 --reason x | grep -q "never pulled back"; ok $? "bleeding is never pulled back"
P --pull-back edge 0.3.202 | grep -q "needs --reason"; ok $? "pull-back needs a reason"
[ "$FAILS" = 0 ] && echo PASS || { echo "$FAILS FAILED"; exit 1; }
