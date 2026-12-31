#!/bin/bash
# Tests promote.sh against a fake skopeo and take-number.sh against local bare repos (no registry, no GitHub). Prints PASS or the first failure.
set -u
HERE=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT; FAILS=0
ok() { if [ "$1" = 0 ]; then echo "ok   $2"; else echo "FAIL $2"; FAILS=$((FAILS+1)); fi; }
# --- take-number: six at once get six different numbers, none twice
git init -q --bare "$T/remote.git"; git init -q "$T/src"; ( cd "$T/src" && git commit -q --allow-empty -m x && git remote add o "$T/remote.git" && git push -q o HEAD:refs/heads/next )
C=$(git -C "$T/src" rev-parse HEAD)
export NUMBERS_REMOTE=$T/remote.git NUMBERS_NS=refs/numbers-test NUMBERS_CACHE=$T/cache.git NUMBERS_NOW=2026-12-29T12:00:00Z   # before daily-from: the old counter
for i in 1 2 3 4 5 6; do "$HERE/take-number.sh" "$C" >"$T/n$i" 2>/dev/null & done; wait
[ "$(cat "$T"/n? | sort -u | wc -l)" = 6 ]; ok $? "six callers, six different numbers"
[ "$(cat "$T"/n? | sort -V | head -1)" = 0.3.200 ]; ok $? "the first number is 0.3.200"
# --- take-number, daily numbers YY.M.DDNN (from daily-from in version-line)
tk() { NUMBERS_DAILY_FROM=2026-12-30T07:00:00Z NUMBERS_NOW=$1 NUMBERS_FIRST_OF_DAY=${2:-0} "$HERE/take-number.sh" "$C" 2>/dev/null; echo "rc=$?"; }
git init -q --bare "$T/r2.git"; git -C "$T/src" push -q "$T/r2.git" HEAD:refs/heads/next; export NUMBERS_REMOTE=$T/r2.git NUMBERS_CACHE=$T/cache2.git
[ "$(tk 2026-12-30T07:30:00Z 0 | tr '\n' ' ')" = "rc=75 " ]; ok $? "before the day's first build is taken (07:30, before 09:00 UTC) a later build waits (exit 75)"
[ "$(tk 2026-12-30T07:00:00Z 1 | tr '\n' ' ')" = "26.12.3000 rc=0 " ]; ok $? "the cut's first build of a day is DD00 (26.12.3000)"
[ "$(tk 2026-12-30T07:05:00Z 1 | tr '\n' ' ')" = "rc=1 " ]; ok $? "the day's first number is not given twice"
[ "$(tk 2026-12-30T08:00:00Z 0 | tr '\n' ' ')" = "26.12.3001 rc=0 " ]; ok $? "the next build that day is 26.12.3001"
[ "$(tk 2026-12-30T09:30:00Z 0 | tr '\n' ' ')" = "26.12.3002 rc=0 " ]; ok $? "and then 26.12.3002"
[ "$(tk 2026-12-31T10:00:00Z 0 | tr '\n' ' ')" = "26.12.3101 rc=0 " ]; ok $? "after 09:00 UTC a later build takes DD01 when the day's first was never taken (26.12.3101)"
[ "$(tk 2027-01-01T07:00:00Z 1 | tr '\n' ' ')" = "27.1.0 rc=0 " ]; ok $? "the first build on the 1st of a month is .0 (27.1.0)"
[ "$(tk 2027-01-01T08:00:00Z 0 | tr '\n' ' ')" = "27.1.101 rc=0 " ]; ok $? "and the next that day 27.1.101"
[ "$(tk 2027-01-01T09:00:00Z 0 | tr '\n' ' ')" = "27.1.102 rc=0 " ]; ok $? "then 27.1.102"
[ "$(tk 2027-01-02T07:00:00Z 1 | tr '\n' ' ')" = "27.1.200 rc=0 " ]; ok $? "the 2nd: 27.1.200"
for i in 1 2 3 4 5 6; do NUMBERS_DAILY_FROM=2026-12-30T07:00:00Z NUMBERS_NOW=2027-02-10T12:00:00Z "$HERE/take-number.sh" "$C" >"$T/d$i" 2>/dev/null & done; wait
[ "$(cat "$T"/d? | sort -u | wc -l)" = 6 ] && [ "$(cat "$T"/d? | sort -t. -k3 -n | head -1)" = 27.2.1001 ]; ok $? "six at once on one day: six different numbers 27.2.1001 ... 27.2.1006"
[ "$(NUMBERS_EXACT=26.12.0 NUMBERS_NOW=2026-12-30T12:00:00Z tk 2026-12-30T12:00:00Z 0 | tr '\n' ' ')" = "26.12.0 rc=0 " ]; ok $? "a number can be taken by hand (NUMBERS_EXACT): 26.12.0"
[ "$(NUMBERS_EXACT=26.12.0 tk 2026-12-30T13:00:00Z 0 | tr '\n' ' ')" = "rc=1 " ]; ok $? "a number taken by hand is not given twice"
[ "$(NUMBERS_EXACT=abc tk 2026-12-30T13:00:00Z 0 | tr '\n' ' ')" = "rc=1 " ]; ok $? "a hand number must look like a build number"
# the numbers compare as numbers: 0.3.293 < 26.12.3000 < 26.12.3001 < 27.1.0 < 27.1.101 (promote.sh key())
k() { python3 -c 'import sys;print("%020d.%020d.%020d" % tuple(int(x) for x in sys.argv[1].split(".")))' "$1"; }
[ "$(printf '%s\n' 27.1.101 26.12.3001 0.3.293 27.1.0 26.12.3000 | while read v; do echo "$(k $v) $v"; done | sort | awk '{print $2}' | tr '\n' ' ')" = "0.3.293 26.12.3000 26.12.3001 27.1.0 27.1.101 " ]; ok $? "the numbers sort as numbers (key() of promote.sh)"
unset NUMBERS_REMOTE NUMBERS_NS NUMBERS_CACHE NUMBERS_NOW
# --- promote
mkdir "$T/fx"; mk() { echo "{\"manifests\":[$(for a in $3; do printf '{"platform":{"architecture":"%s"}},' $a; done | sed 's/,$//')]}" > "$T/fx/$1.raw"
  echo "{\"Labels\":{\"org.opencontainers.image.version\":\"$2\",\"com.modcron.core.revision\":\"unknown\"}}" > "$T/fx/$1.labels"; echo "sha256:$1" > "$T/fx/$1.digest"; }
mk 0.3.200 0.3.200 "amd64"; mk 0.3.201 0.3.201 "amd64"; mk 0.3.202 0.3.202 "amd64 arm64"; mk 0.3.203 bad "amd64 arm64"; mk 90.1.0 90.1.0 "amd64 arm64"; mk 90.1.1 90.1.1 "amd64 arm64"
mkdir -p "$T/fakebin"; printf '#!/bin/bash\n# no GitHub in this test: no published list of moves, every upload is accepted\n[ "$1 $2" = "release view" ] && exit 1; exit 0\n' > "$T/fakebin/gh"; chmod +x "$T/fakebin/gh"
mkdir "$T/cond"; P() { env PATH="$T/fakebin:$PATH" FX="$T/fx" SKOPEO="$HERE/tests/fake-skopeo.sh" PROMOTE_STATE="$T/state" PROMOTE_CONDITIONS="$T/cond" "$HERE/promote.sh" "$@" --first-list 2>&1; }
cond() { echo "$1 $(date +%s)" > "$T/cond/passed"; }   # the conditions file of a cut: the number and a recent time
P bleeding 0.3.201 | grep -q '|bleeding|0.3.201|'; ok $? "bleeding moves to 0.3.201"
P bleeding 0.3.200 | grep -q "only moves up"; ok $? "bleeding refuses a lower number"
P bleeding 0.3.201 | grep -q "at 0.3.201 already"; ok $? "the same number is a no-op"
cond 0.3.201; P edge 0.3.201 | grep -q "amd64 and arm64"; ok $? "edge refuses an amd64-only build"
cond 0.3.202; P edge 0.3.202 | grep -q "known-issues/0.3.202.txt is missing"; ok $? "edge refuses a number without a known-issues file"
P edge 0.3.203 | grep -q "mistagged"; ok $? "a mistagged image is refused"
lcond() { echo "$1 ${2:-$(date +%s)}" > "$T/cond/latest-passed"; }   # the lock file of latest: the number and a time (written by the guard that checked this number)
rm -f "$T/cond/latest-passed"; P latest 0.3.202 | grep -q "conditions for latest not met"; ok $? "latest without its lock file is refused (0.x too)"
lcond 0.3.202; P latest 0.3.202 | grep -q "known-issues/0.3.202.txt is missing"; ok $? "latest (0.x) with its lock file is allowed in principle but needs the known-issues file like edge"
# --- latest: the lock and the .0 rule (neutral numbers 90.1.x)
rm -f "$T/cond/latest-passed"; P latest 90.1.0 | grep -q "conditions for latest not met"; ok $? "latest: no lock file: refused"
lcond 90.1.1; P latest 90.1.0 | grep -q "conditions for latest not met"; ok $? "latest: a lock file naming ANOTHER number: refused"
lcond 90.1.0 $(( $(date +%s) - 30000 )); P latest 90.1.0 | grep -q "conditions for latest not met"; ok $? "latest: an old lock file (> 6 h): refused"
echo "garbage" > "$T/cond/latest-passed"; P latest 90.1.0 | grep -q "conditions for latest not met"; ok $? "latest: an unreadable lock file: refused"
lcond 90.1.0; P latest 90.1.0 | grep -q "known-issues/90.1.0.txt is missing"; ok $? "latest: the monthly version 90.1.0 with a fresh lock goes past the lock and the .0 rule (stops at the next fact)"
lcond 90.1.1; P latest 90.1.1 | grep -q "takes the monthly version (YY.M.0); for an earlier move use --early with --reason"; ok $? "latest: 90.1.1 without --early: refused with the .0 sentence"
P latest 90.1.1 --early | grep -q "needs --reason"; ok $? "latest: --early without --reason: refused"
P latest 90.1.1 --early --reason x | grep -q "known-issues/90.1.1.txt is missing"; ok $? "latest: 90.1.1 --early --reason with a fresh lock goes past the lock and the .0 rule"
rm -f "$T/cond/latest-passed"; P latest 90.1.1 --early --reason x | grep -q "conditions for latest not met"; ok $? "latest: --early does not open the lock"
P --pull-back latest 90.1.1 --reason x | grep -q "never promoted"; ok $? "latest: a pull-back is not locked and not under the .0 rule (it stops at its own rule)"
DRY=1 P latest 90.1.0 | grep -q "known-issues/90.1.0.txt is missing"; ok $? "latest: DRY=1 needs no lock file"
P edge 90.1.0 | grep -q "refused: conditions not met"; ok $? "edge: still needs its own file (an old-style latest lock does not open it)"
P --pull-back bleeding 0.3.200 --reason x | grep -q "never pulled back"; ok $? "bleeding is never pulled back"
P --pull-back edge 0.3.202 | grep -q "needs --reason"; ok $? "pull-back needs a reason"
[ "$FAILS" = 0 ] && echo PASS || { echo "$FAILS FAILED"; exit 1; }
