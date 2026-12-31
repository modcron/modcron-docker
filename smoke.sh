#!/bin/bash
# Smoke test of a built Modcron image (amd64), run locally with buildah. Prints one line per check and ends with
# "SMOKE OK" or "SMOKE FAILED: <what>". Needs: sudo buildah (vfs), curl, python3, node with the UI checked out and built.
#   ./smoke.sh <local image ref> <modcron-ui directory with node_modules> [<image ref of the previous published image>]
# Checks: a fresh volume starts; health answers; the example flows are there; the "Trigger by hand" example passes a message;
# the UI's browser checks pass against this container's own server; a Native Function deploys and runs (needs the JDK); stop is soft; a volume made by the previous image starts
# under this one with its data and key; an unwritable /data is refused in one line.
set -uo pipefail
IMG=${1:?local image ref}; UI=${2:?the UI directory}; PREV=${3:-}
S="sudo buildah --storage-driver vfs"
# Every smoke run has a working folder and ports of its own (nothing is shared with another run, and each run's output stays): SMOKE_DIR and SMOKE_PORT override.
RUNID=$(date -u +%Y%m%dT%H%M%S)-$$
T=${SMOKE_DIR:-$HOME/build/smoke/run-$RUNID}
if [ -n "${SMOKE_PORT:-}" ]; then PORT=$SMOKE_PORT; else PORT=$((19000 + ($$ % 4000) * 2)); while ss -ltn 2>/dev/null | awk '{print $4}' | grep -q -E ":($PORT|$((PORT+1)))$"; do PORT=$((PORT+2)); done; fi
FLOW=$((PORT+1))
# One smoke at a time on a machine: a second one waits here instead of wiping the first one's folder and sharing its port (SMOKE_LOCK names the lock file).
exec 7>"${SMOKE_LOCK:-${TMPDIR:-/tmp}/modcron-smoke.lock}"; flock -n 7 || { echo "another smoke is running on this machine: waiting for it ($(date -u +%T))"; flock 7; echo "the other smoke has ended: starting ($(date -u +%T))"; }
U=http://127.0.0.1:$PORT/api/v1
sudo rm -rf "$T"; mkdir -p "$T"
ln -sfn "$T" "$(dirname "$T")/last" 2>/dev/null   # the newest run, for whoever looks
find "$(dirname "$T")" -maxdepth 1 -name 'run-*' -mmin +2880 -exec sudo rm -rf {} + 2>/dev/null   # runs older than two days
# Nothing a test starts calls out: a dead proxy catches any call to the network, and the plugin catalogue is read from a copy handed in as a file (the real
# catalogue's files, fetched here by this script, not by the server under test; the server's built-in key checks them). No copy: the catalogue checks are skipped.
TESTENV=(--env HTTPS_PROXY=http://127.0.0.1:9 --env NO_PROXY=localhost,127.0.0.1)
CATD=${SMOKE_CATALOGUE:-$HOME/build/catreal}; mkdir -p "$CATD"
for f in catalogue.json catalogue.json.sig; do curl -sfL -m 60 -o "$CATD/$f.new" "https://github.com/modcron/marketplace/releases/download/catalogue/$f" 2>/dev/null && mv -f "$CATD/$f.new" "$CATD/$f"; done
if [ -s "$CATD/catalogue.json" ] && [ -s "$CATD/catalogue.json.sig" ]; then
  HAVECAT=1; TESTENV+=(--env MODCRON_PLUGINS_CATALOGUE_URL=file:///catalogue/ --volume "$CATD:/catalogue:ro")
else HAVECAT=0; echo "catalogue copy: none (the catalogue checks are skipped)"; fi
fail() { echo "SMOKE FAILED: $*"; cleanup; exit 1; }
CTRS=()
cleanup() { stopsrv; for c in "${CTRS[@]:-}"; do [ -n "$c" ] && $S rm "$c" >/dev/null 2>&1; done; return 0; }
stopsrv() { local p; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && sudo kill -TERM "$p" 2>/dev/null; done
  for _ in $(seq 1 40); do pgrep -x java >/dev/null || return 0; local any=""; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && any=1; done; [ -z "$any" ] && return 0; sleep 1; done; return 0; }
waitup() { for _ in $(seq 1 100); do [ "$(curl -s -o /dev/null -w '%{http_code}' $U/health)" = 200 ] && return 0; sleep 2; done; return 1; }
startctr() {  # <image> <volume dir> <log> [extra env...]
  local image=$1 vol=$2 log=$3; shift 3
  local c; c=$($S from --platform linux/amd64 "$image" | tail -1); CTRS+=("$c")
  # MUTATE='<shell>' changes the files of the class-cache test cases (run inside /opt/modcron/app of this container)
  if [ -n "${MUTATE:-}" ]; then local m; m=$($S mount "$c"); sudo bash -c "cd $m/opt/modcron/app && $MUTATE" >/dev/null 2>&1; fi
  ( timeout 1500 $S run --isolation chroot --network host --env MODCRON_PUBLIC_URL=http://127.0.0.1:$PORT "${TESTENV[@]}" "$@" --volume "$vol:/data" "$c" -- /opt/modcron/entrypoint.sh --server.port=$PORT --modcron.flow-listener-port=$FLOW > "$log" 2>&1 7>&- 9>&- & )   # the server keeps neither the smoke lock nor the caller's lock after the smoke has ended
}
key_of() { sudo cat "$1/first-access-key.txt" | tr -d '\n'; }
api() { curl -s -H "Authorization: Bearer $(key_of "$1")" "$U/$2"; }

# 1. a fresh volume
V1=$T/fresh; mkdir -p "$V1"; chmod 777 "$V1"
T0=$(date +%s.%N)
startctr "$IMG" "$V1" "$T/fresh.log"
waitup || fail "the image did not answer health on a fresh volume (log: $(grep -m1 -E 'modcron: .*(not|refus)|ERROR' "$T/fresh.log" | cut -c1-150))"
grep -q '^modcron: heap -Xmx' "$T/fresh.log" || fail "no heap line at start"
echo "start-up: health 200 after $(python3 -c "import time;print(round(time.time()-$T0,1))") s from the run command (this machine's load counts: compare runs, not machines); $(grep -a '^modcron: class cache' "$T/fresh.log" | sed 's/^modcron: class cache: //' | tr '\n' '|')"
[ "$(grep -c 'truffleattach' "$T/fresh.log")" = 0 ] || fail "the script engine's start-up warning (Truffle, 'truffleattach') is in the log: its cache folder is not writable"
echo "start: $(grep -m1 '^modcron: heap' "$T/fresh.log" | cut -c1-120)"
sleep 3; [ "$(grep -a -c '^WARNING:' "$T/fresh.log")" = 0 ] || fail "the JVM's own WARNING: lines are in the log at start ($(grep -a -m1 '^WARNING:' "$T/fresh.log" | cut -c1-120))"
echo "no JVM WARNING: line at start"
grep -a -q "Modcron pre-release. Copyright © 2026 Luumo Factory Limited. All rights reserved. For evaluation and non-commercial use only." "$T/fresh.log" || fail "the server's own licence notice (Modcron's statement, in full) is not in the start log"
echo "the server prints the licence notice in full"
# a numbered image carries the address of its version's known-issues page and nothing else: no list that could go stale, and the start line says "version"
KIC=${CTRS[${#CTRS[@]}-1]}; KIM=$($S mount "$KIC" 2>/dev/null)
if [ -n "$KIM" ] && sudo test -s "$KIM/opt/modcron/KNOWN-ISSUES-URL"; then
  KIURL=$(sudo head -1 "$KIM/opt/modcron/KNOWN-ISSUES-URL")
  [ "$(sudo cat "$KIM/opt/modcron/KNOWN-ISSUES.txt" | wc -l)" -le 1 ] && sudo cat "$KIM/opt/modcron/KNOWN-ISSUES.txt" | grep -q -F "$KIURL" || fail "a numbered image must carry only the address of its known-issues page (KNOWN-ISSUES.txt holds more than one line or not the address $KIURL)"
  grep -a -q -F "modcron: known issues of this version: $KIURL" "$T/fresh.log" || fail "the start line 'modcron: known issues of this version: $KIURL' is not in the start log (found: $(grep -a -m1 'known issues' "$T/fresh.log" | cut -c1-120))"
  ! grep -a -q 'known issues of this build' "$T/fresh.log" || fail "the start line still says 'known issues of this build'"
  echo "known issues: the image carries only the address of its version's page ($KIURL); the start line says 'of this version'"
else echo "known issues: not a numbered image (no address file), the address check is skipped"; fi
grep -m1 '^modcron: .*bleeding' "$T/fresh.log" | cut -c1-110
# a bundled plugin that reports a -SNAPSHOT version is allowed in a bleeding image, never in an edge image (the channel is in the image's label)
CHAN=${SMOKE_CHANNEL:-$($S inspect "$IMG" | python3 -c 'import sys,json;d=json.load(sys.stdin);print((d.get("OCIv1",{}).get("config",{}).get("Labels") or d.get("Docker",{}).get("config",{}).get("Labels") or {}).get("com.modcron.channel",""))' 2>/dev/null)}
SNAPS=$(api "$V1" plugins | python3 -c 'import sys,json;print(", ".join("%s %s" % (p["name"], p.get("version")) for p in json.load(sys.stdin) if "SNAPSHOT" in str(p.get("version")) and p.get("origin") == "bundled"))' 2>/dev/null)
if [ "$CHAN" = edge ] && [ -n "$SNAPS" ]; then fail "an edge image must not bundle snapshot plugins: $SNAPS"; fi
echo "bundled plugins: channel '$CHAN', snapshot versions: ${SNAPS:-none}"
counts=$(api "$V1" server | python3 -c 'import sys,json;c=json.load(sys.stdin)["counts"];print(c["namespaces"],c["flows"],c["nodes"])' 2>/dev/null)
[ "$counts" = "2 3 7" ] || fail "the example flows are not there (namespaces flows nodes: '$counts')"
echo "fresh volume: healthy, examples there (2 namespaces, 3 flows, 7 nodes)"
# 1b. the image's own HEALTHCHECK follows the port the server was given (this run: --server.port=$PORT, not 8080)
HC=$($S inspect "$IMG" | python3 -c 'import sys,json;d=json.load(sys.stdin);t=(d.get("Docker",{}).get("config",{}).get("Healthcheck") or d.get("OCIv1",{}).get("config",{}).get("Healthcheck") or {}).get("Test") or [];print(t[-1] if len(t)>1 and t[0]=="CMD" else "")' 2>/dev/null)
[ -n "$HC" ] || fail "the image has no HEALTHCHECK command to test"
HCC=${CTRS[0]}
$S run --isolation chroot --network host "$HCC" -- bash -c "$HC" >/dev/null 2>&1 || fail "the HEALTHCHECK fails against the server on port $PORT"
# 1c. installation statistics (a core that has them): this fresh server was started as a user's would be (setting on; the dead proxy catches any call), so it
# must say it would report: the key is in the image (an ID starting mc1-), the channel is the image's. Every server started after this one has statistics off.
M0=$($S mount "${CTRS[0]}" 2>/dev/null); SJ="$M0/opt/modcron/app/modcron-server.jar"
SJL=$(sudo unzip -l "$SJ" 2>/dev/null)   # (not piped into grep -q: under pipefail unzip would be cut off)
if grep -q 'com/modcron/server/statistics/InstallationStatistics.class' <<< "$SJL"; then
  HASKEY=0; grep -q 'META-INF/modcron/installation-statistics.properties' <<< "$SJL" && HASKEY=1
  [ "${SMOKE_EXPECT_STATS_KEY:-0}" != 1 ] || [ $HASKEY = 1 ] || fail "this build was to carry the installation statistics key, and the server jar has none"
  SJN=$(api "$V1" installation-statistics)
  STATSOUT=$(printf '%s' "$SJN" | python3 -c '
import sys,json,re
d=json.load(sys.stdin); i=d.get("installationId") or ""
print("sending=%s id=%s channel=%s nextAt=%s last=%s" % (d.get("sending"), ("mc1" if re.fullmatch(r"mc1-[0-9a-hjkmnp-tv-z]{20}-[0-9a-hjkmnp-tv-z]{8}", i) else i[:4]), ((d.get("now") or {}).get("modcron") or {}).get("channel"), "set" if d.get("nextAt") else None, d.get("last")))' 2>/dev/null)
  if [ $HASKEY = 1 ]; then
    [ "$STATSOUT" = "sending=True id=mc1 channel=$CHAN nextAt=set last=None" ] || fail "installation statistics on a normally started server: wanted 'sending=True id=mc1 channel=$CHAN nextAt=set last=None', got '$STATSOUT'"
    echo "installation statistics: a normally started server would report (setting on, key present, an mc1- ID, channel $CHAN); nothing was sent (dead proxy, first report not due yet)"
  else
    echo "installation statistics: this image has no key: keyless ($STATSOUT); nothing is sent"
  fi
  TESTENV+=(--env MODCRON_INSTALLATION_STATISTICS_NEVER=true)
else echo "installation statistics: not in this core: skipped"; fi
$S umount "${CTRS[0]}" >/dev/null 2>&1
[ "$($S run --isolation chroot "$HCC" -- cat /tmp/modcron-port 2>/dev/null | tr -d '\r\n')" = "$PORT" ] || fail "the entrypoint did not record port $PORT for the health check"
$S run --isolation chroot --network host "$HCC" -- bash -c "echo 9 > /tmp/modcron-port; $HC" >/dev/null 2>&1 && fail "the HEALTHCHECK passed with a dead port (it does not read the recorded port)"
$S run --isolation chroot "$HCC" -- bash -c "echo $PORT > /tmp/modcron-port" >/dev/null 2>&1
echo "healthcheck: follows the server's port ($PORT), asks /api/v1/health, fails on a dead port"
code=$(curl -s -o "$T/index.html" -w '%{http_code}' "http://127.0.0.1:$PORT/"); [ "$code" = 200 ] && grep -qi '<html' "$T/index.html" || fail "the UI index does not load (HTTP $code)"
echo "UI index loads"
# the plugin catalogue is private/missing for now: the server must start clean without it
if grep -q ' ERROR ' "$T/fresh.log"; then fail "an ERROR line in the server log at start: $(grep -m1 ' ERROR ' "$T/fresh.log" | cut -c1-160)"; fi
al=$(api "$V1" alarms | python3 -c 'import sys,json
d=json.load(sys.stdin); d=d if isinstance(d,list) else d.get("alarms",d)
bad=[a for a in d if any(w in json.dumps(a) for w in ("plugin-not-loaded","plugin-withdrawn","catalogue"))]
print(len(bad), json.dumps(bad)[:200] if bad else "")' 2>/dev/null)
[ "${al%% *}" = 0 ] || fail "a plugin or catalogue alarm at start: $al"
mk=$(curl -s -o "$T/marketplace.json" -w '%{http_code}' -H "Authorization: Bearer $(key_of "$V1")" "$U/marketplace")
if [ "$HAVECAT" != 1 ]; then echo "marketplace: no catalogue copy, skipped"
elif [ "$mk" = 404 ]; then echo "marketplace: not in this build (404), skipped"
else
  # Either nothing is published yet (200, no plugins, the error in words) or the catalogue was fetched (a time of fetching, no
  # error, a list of plugins). The fetch runs just after the start, so wait a little for the one or the other.
  res=""
  for _ in $(seq 1 15); do
    curl -s -o "$T/marketplace.json" -H "Authorization: Bearer $(key_of "$V1")" "$U/marketplace"
    res=$(python3 - "$T/marketplace.json" <<'P' 2>&1
import sys,json
d=json.load(open(sys.argv[1])); c=d.get("catalogue") or {}; e=c.get("error") or ""
if e:
    assert d.get("plugins")==[], "plugins not empty with an error"
    assert e.startswith("The plugin catalogue couldn't be fetched: nothing is published at "), "error not in the expected words: "+e[:80]
    print("ok-unpublished", e[:90])
elif c.get("fetchedAt"):
    ids={p.get("id") or p.get("name") for p in (d.get("plugins") or [])}
    need={"modcron-nodes-microsoft","modcron-nodes-google","modcron-nodes-gowa"}
    assert need<=ids, "the catalogue lists "+str(sorted(ids))+", not microsoft, google and gowa"
    assert c.get("signedBy"), "a fetched catalogue without a signer"
    assert (c.get("sequence") or 0)>=1, "sequence below 1"
    print("ok-published", len(d["plugins"]), "plugins listed, signed by", c.get("signedBy"), "sequence", c.get("sequence"))
else:
    print("wait")
P
)
    case "$res" in ok-*) break ;; esac
    sleep 2
  done
  case "$res" in ok-*) ;; *) fail "GET /marketplace is neither 'nothing published yet, in words' nor a fetched catalogue ($res; $(head -c 160 "$T/marketplace.json"))" ;; esac
  echo "marketplace: $res"
  echo "marketplace answers 200 (${res%% *}), no catalogue alarm, no ERROR line"
  # an edge image: no bundled plugin may have an update offered by the catalogue it was built with (its bundled jar must BE that release)
  if [ "$CHAN" = edge ] && case "$res" in ok-published*) true ;; *) false ;; esac; then
    UPD=$(python3 - "$T/marketplace.json" <<'P2'
import sys,json
d=json.load(open(sys.argv[1]))
print(", ".join("%s %s (update %s offered)" % (p.get("id"), (p.get("installed") or {}).get("version"), p.get("updateAvailable") if not isinstance(p.get("updateAvailable"), bool) else "to a newer version") for p in d.get("plugins", []) if (p.get("installed") or {}).get("origin") == "bundled" and p.get("updateAvailable")))
P2
)
    [ -z "$UPD" ] || fail "an edge image bundles a plugin the catalogue offers an update for: $UPD"
    echo "bundled plugins: no update offered by the catalogue"
  fi
fi
# 2. the example passes a message
curl -s -o /dev/null -X POST -H "Authorization: Bearer $(key_of "$V1")" -H 'Content-Type: application/json' -d '{"payload":{"smoke":42}}' "$U/nodes/by-hand-manual/trigger"
ok=""; for _ in $(seq 1 20); do
  api "$V1" "log?namespaceId=examples" | python3 -c 'import sys,json
sys.exit(0 if any(e.get("nodeId")=="by-hand-debug" and "smoke" in e.get("text","") and "42" in e.get("text","") for e in json.load(sys.stdin)) else 1)' 2>/dev/null && { ok=1; break; }
  sleep 1; done
[ -n "$ok" ] || fail "the Trigger by hand example did not pass its message to Debug"
ue=$(api "$V1" server | python3 -c 'import sys,json;print(json.load(sys.stdin)["unhandledErrors"])' 2>/dev/null); [ "$ue" = 0 ] || fail "unhandled errors after the example message: $ue"
echo "example flow: a message passed (0 unhandled errors) Trigger by hand -> Debug"
# When the browser checks fail: what the server is doing (a thread dump with the virtual threads, and how long three
# whole-configuration reads take), kept in $T for whoever reads the failure. Needs a JDK's jcmd on the host.
warmup_probe() {   # after the browser checks, pass or fail: the server's threads by CPU and the number of warm-up threads, as two lines of the log
  local p P=""; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && P=$p; done
  [ -n "$P" ] || return 0
  echo "server threads by CPU after the browser checks (top -H, second sample):"; top -H -b -n2 -d2 -p "$P" 2>/dev/null | awk '/^top -/{n++} n==2' | head -14
  local jc; jc=$(command -v jcmd || ls /opt/java/*/bin/jcmd 2>/dev/null | head -1)
  [ -n "$jc" ] && echo "warm-up threads in the thread print: $(sudo "$jc" "$P" Thread.print 2>/dev/null | grep -c modcron-js-warmup)"
  return 0
}
dump_threads() {
  local p P="" k; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && P=$p; done
  [ -n "$P" ] || return 0; k=$(key_of "$V1")
  { for c in server draft running; do echo "GET /$c: $(curl -s -m 40 -o /dev/null -w '%{http_code} in %{time_total}s' -H "Authorization: Bearer $k" "$U/$c")"; done; } > "$T/after-failure.txt" 2>&1
  local jc; jc=$(command -v jcmd || ls /opt/java/*/bin/jcmd 2>/dev/null | head -1); [ -n "$jc" ] || return 0
  sudo "$jc" "$P" Thread.dump_to_file -format=text /tmp/smoke-threads.txt >/dev/null 2>&1 \
    && sudo cp "/proc/$P/root/tmp/smoke-threads.txt" "$T/threads.txt" 2>/dev/null && sudo chmod 644 "$T/threads.txt"
  echo "after the failure: $(tr '\n' ';' < "$T/after-failure.txt"); thread dump: $T/threads.txt" >&2
}
# 3. the UI's browser checks. With installation statistics on, the UI shows its terms notice (a third paragraph) and waits for "I understand", which the
# browser checks do not press: they run on this volume's server started again with statistics off (as the nightly runs them).
stopsrv; sleep 2
startctr "$IMG" "$V1" "$T/fresh-e2e.log"
waitup || fail "the image did not answer health when started again on the same volume for the browser checks"
#    the UI's browser checks against this server
E2E="$T/e2e"; mkdir -p "$E2E"
( cd "$UI" && MODCRON_URL="http://127.0.0.1:$PORT" MODCRON_KEY="$(key_of "$V1")" MODCRON_E2E_OUT="$E2E" timeout 900 npm run e2e ) > "$T/e2e.log" 2>&1
warmup_probe
passed=$(sed -n 's/^ *\([0-9][0-9]*\) passed.*/\1/p' "$T/e2e.log" | tail -1); failed=$(sed -n 's/^ *\([0-9][0-9]*\) failed.*/\1/p' "$T/e2e.log" | tail -1)
# SMOKE_ALLOW_E2E_RED="<spec file>:<line>:" (off unless set): ONE named browser check may be the only red; it is printed in full below, kept in $T/e2e.log and $E2E, and the
# smoke goes on. Any other failed check, or a second one, still fails here. Conditions: (1) set only on the release decision's word, which names the check and the file that
# classifies its red; (2) the last line of this script says that the smoke ran with one allowed red and whether that red showed, so nobody reads "SMOKE OK" without it;
# (3) never a standing setting: the next release runs without it.
known=""
if [ -n "${SMOKE_ALLOW_E2E_RED:-}" ] && [ -n "${passed:-}" ] && [ "${failed:-0}" = 1 ]; then
  red=$(sed -n '/^  1 failed/{n;p}' "$T/e2e.log" | sed 's/^ *//')
  case "$red" in "$SMOKE_ALLOW_E2E_RED"*) known=1 ;; esac
fi
if [ -n "$known" ]; then
  echo "UI browser checks against the container: $passed passed, 1 failed, the one named in SMOKE_ALLOW_E2E_RED ($SMOKE_ALLOW_E2E_RED): $red"
  echo "REPORT: that check: $(grep -m1 -E '^ +Error:' "$T/e2e.log" | sed 's/^ *//'); $(grep -m1 -E '^ +Expected:' "$T/e2e.log" | sed 's/^ *//'); $(grep -m1 -E '^ +Received:' "$T/e2e.log" | sed 's/^ *//'); log $T/e2e.log, pictures in $E2E"
else
[ -n "${passed:-}" ] && [ "${failed:-0}" = 0 ] || { dump_threads; fail "the UI browser checks: ${passed:-0} passed, ${failed:-?} failed ($(grep -m1 -E '✘|failed' "$T/e2e.log" | cut -c1-120))" ; }
echo "UI browser checks against the container: $passed passed"
fi
# 3b. a Native Function compiles and runs: deploy a flow with one and read its result (this needs a JDK in the image, not a JRE;
# on a JRE the deploy is refused with "This server's Java runtime has no compiler")
NFOUT=$(U="$U" KEY="$(key_of "$V1")" python3 - <<'PY' 2>&1
import json, os, sys, time, urllib.request, urllib.error
U, K = os.environ["U"], os.environ["KEY"]
def call(m, p, b=None, h=None):
    r = urllib.request.Request(U + p, data=None if b is None else json.dumps(b).encode(), method=m,
                               headers={"Authorization": "Bearer " + K, "Content-Type": "application/json", **(h or {})})
    try:
        with urllib.request.urlopen(r, timeout=120) as x:
            t = x.read(); return x.status, (json.loads(t) if t else None)
    except urllib.error.HTTPError as e:
        t = e.read().decode()
        try: t = json.loads(t)
        except Exception: pass
        return e.code, t
call("POST", "/draft/namespaces", {"id": "nf-smoke", "name": "nf smoke"})
node = lambda i, t, x, cfg=None: {"id": i, "inboxId": i + "-in", "name": i, "type": t, "position": {"x": x, "y": 0}, **({"config": cfg} if cfg else {})}
flow = {"namespaceId": "nf-smoke", "name": "nf", "nodes": [node("nf-m", "manual", 0),
        node("nf-n", "native-function", 300, {"code": 'return message.withPayload(host.json().objectNode().put("answer", 6 * 7));'}),
        node("nf-d", "debug", 600, {"path": "payload"})],
        "connections": [{"id": "c1", "from": {"nodeId": "nf-m", "output": "out"}, "to": {"nodeId": "nf-n"}},
                        {"id": "c2", "from": {"nodeId": "nf-n", "output": "out"}, "to": {"nodeId": "nf-d"}}]}
s, d = call("PUT", "/draft/flows/nf", flow, {"If-Match": "*"})
if s != 200: print("flow refused:", s, str(d)[:200]); sys.exit(1)
s, d = call("POST", "/draft/deploy", {"namespaceIds": ["nf-smoke"]})
if s != 200: print("deploy refused:", s, str(d)[:300]); sys.exit(1)
time.sleep(1); call("POST", "/nodes/nf-m/trigger", {"payload": {}})
for _ in range(20):
    s, d = call("GET", "/log?namespaceId=nf-smoke&limit=20")
    if isinstance(d, list) and any(e.get("nodeId") == "nf-d" and '"answer":42' in e.get("text", "") for e in d): print("ok"); sys.exit(0)
    time.sleep(1)
print("no result from the Native Function in the Debug log"); sys.exit(1)
PY
)
[ "$NFOUT" = ok ] || fail "Native Function: $NFOUT"
echo "Native Function: a flow with one deployed (compiled) and returned its result"
# 4. a soft stop
stopsrv
KEY1=$(key_of "$V1" | sha256sum | cut -c1-12)
# 5. an upgrade from the previous image
if [ -n "$PREV" ]; then
  V2=$T/upgrade; mkdir -p "$V2"; chmod 777 "$V2"
  startctr "$PREV" "$V2" "$T/prev.log"; waitup || fail "the previous image did not start (for the upgrade check)"
  KEY2=$(key_of "$V2" | sha256sum | cut -c1-12); c2=$(api "$V2" server | python3 -c 'import sys,json;c=json.load(sys.stdin)["counts"];print(c["namespaces"],c["flows"],c["nodes"])'); stopsrv
  startctr "$IMG" "$V2" "$T/upgraded.log"; waitup || fail "the new image did not start on a volume made by the previous image"
  c3=$(api "$V2" server | python3 -c 'import sys,json;d=json.load(sys.stdin);c=d["counts"];print(c["namespaces"],c["flows"],c["nodes"],d["unhandledErrors"])'); KEY3=$(key_of "$V2" | sha256sum | cut -c1-12)
  [ "$KEY2" = "$KEY3" ] || fail "the access key changed in the upgrade"
  [ "$c3" = "$c2 0" ] || fail "the upgrade changed the data or raised errors (before '$c2', after '$c3')"
  echo "upgrade from the previous image: data and key kept ($c2), no errors"
  stopsrv
fi
# 6. an unwritable /data is refused in one line (SMOKE_RO=0 leaves it out)
if [ "${SMOKE_RO:-1}" = 1 ]; then
RO=$T/ro; mkdir -p "$RO"; c=$($S from "$IMG" | tail -1); CTRS+=("$c")
out=$(timeout 60 $S run --isolation chroot --network host --volume "$RO:/data:ro" "$c" -- /opt/modcron/entrypoint.sh 2>&1)
printf '%s\n' "$out" | grep -q 'is not writable by user' || fail "an unwritable /data was not refused in words"
echo "unwritable /data: refused in words"
fi
# 7. the class cache (images made with CLASS_CACHE=1 carry /opt/modcron/app/app.aot): used when valid; every mismatch still starts the server with one plain line
cc=$($S from "$IMG" | tail -1); mm=$($S mount "$cc"); HASCACHE=no; sudo test -f "$mm/opt/modcron/app/app.aot" && HASCACHE=yes; $S umount "$cc" >/dev/null 2>&1; $S rm "$cc" >/dev/null 2>&1
runc() {  # <container> <log> [extra buildah run args]
  local cc=$1 log=$2; shift 2
  ( timeout 900 $S run --isolation chroot --network host --env MODCRON_PUBLIC_URL=http://127.0.0.1:$PORT "${TESTENV[@]}" "$@" --volume "$VC:/data" "$cc" -- /opt/modcron/entrypoint.sh --server.port=$PORT --modcron.flow-listener-port=$FLOW > "$log" 2>&1 & )
}
line() { grep -a "^modcron: class cache" "$1" | sed 's/^modcron: class cache: //' | tr '\n' '|'; }
if [ "$HASCACHE" = yes ]; then
  grep -q '^modcron: class cache: in use' "$T/fresh.log" || fail "the class cache of this image is not in use on a fresh start (got: $(line "$T/fresh.log"))"
  ! grep -a -q -i '\[aot\]\|\[cds\]\|restricted method' "$T/fresh.log" || fail "JVM lines ([aot], [cds], restricted method) in the fresh start's log"
  VC=$T/cc; sudo rm -rf "$VC"; mkdir -p "$VC"; chmod 777 "$VC"
  CA=$($S from "$IMG" | tail -1); CTRS+=("$CA")
  runc "$CA" "$T/cc1.log" --env MODCRON_PLUGINS_NATIVE_ACCESS=ssh; waitup || fail "class cache: no start with a plugin named for native access"
  [ "$(line "$T/cc1.log" | cut -d'|' -f1)" = "in use" ] && grep -a -q '^modcron: native access allowed for: ssh' "$T/cc1.log" || fail "class cache: not in use when the native-access setting names a plugin (got: $(line "$T/cc1.log"))"
  stopsrv; sleep 2
  runc "$CA" "$T/cc2.log" --env MODCRON_CLASS_CACHE=false; waitup || fail "class cache: no start with MODCRON_CLASS_CACHE=false"
  [ "$(line "$T/cc2.log")" = "off (MODCRON_CLASS_CACHE=false)|" ] || fail "class cache: MODCRON_CLASS_CACHE=false does not say 'off (MODCRON_CLASS_CACHE=false)' (got: $(line "$T/cc2.log"))"
  stopsrv; sleep 2
  CM=$($S mount "$CA")
  for cs in "truncated|truncate -s 50000000 app/app.aot" "a lib jar altered|j=\$(ls app/lib/*.jar | head -1); cp \$j /tmp/x.jar; printf x >> /tmp/x.jar; cat /tmp/x.jar > \$j" "the server jar's time|touch -d 2030-01-01 app/modcron-server.jar"; do
    name=${cs%%|*}; snip=${cs#*|}; sudo bash -c "cd $CM/opt/modcron && $snip" >/dev/null 2>&1
    runc "$CA" "$T/cc3.log"; waitup || fail "class cache case '$name': the server did not start"
    grep -a -q "^modcron: class cache: not used" "$T/cc3.log" || fail "class cache case '$name': no plain 'not used' line (got: $(line "$T/cc3.log"))"
    ! grep -a -q -i '\[aot\]\|\[cds\]' "$T/cc3.log" || fail "class cache case '$name': the JVM's own [aot] lines are in the log"
    stopsrv; sleep 2
  done
  echo "class cache: in use on a fresh start and with a plugin named for native access; off with MODCRON_CLASS_CACHE=false; a truncated file, an altered lib jar and a changed jar time are ignored in one plain line with a normal start"
else echo "class cache: none in this image"; fi
# 8. the collector: Serial below a 256 MB heap, G1 from 256 MB, MODCRON_GC overrides, a wrong value is refused; the class cache is in use under both
jcmd() { local p; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && { tr '\0' ' ' < /proc/$p/cmdline; return; }; done; }
gc_case() {  # <name> <expected collector> <extra env as --env args...>
  local name=$1 want=$2; shift 2
  VC=$T/gc; sudo rm -rf "$VC"; mkdir -p "$VC"; chmod 777 "$VC"
  startctr "$IMG" "$VC" "$T/gc.log" "$@"; waitup || fail "collector case '$name': the server did not start"
  grep -a -q "^modcron: collector: $want (" "$T/gc.log" || fail "collector case '$name': expected 'collector: $want' (got: $(grep -a '^modcron: collector' "$T/gc.log"))"
  local jc; jc=$(jcmd)
  if [ "$want" = serial ]; then
    case "$jc" in *UseSerialGC*) ;; *) fail "collector case '$name': the JVM has no -XX:+UseSerialGC" ;; esac
    case "$jc" in *G1PeriodicGCInterval*) fail "collector case '$name': a G1-only flag under Serial" ;; esac
  else
    case "$jc" in *UseG1GC*G1PeriodicGCInterval*) ;; *) fail "collector case '$name': the JVM has not G1 with its periodic collection" ;; esac
    case "$jc" in *UseSerialGC*) fail "collector case '$name': Serial under G1" ;; esac
  fi
  [ "$HASCACHE" != yes ] || grep -a -q '^modcron: class cache: in use' "$T/gc.log" || fail "collector case '$name': the class cache is not in use under $want"
  stopsrv; sleep 2
}
gc_case "heap 128m" serial --env MODCRON_HEAP=128m
gc_case "heap 256m" g1 --env MODCRON_HEAP=256m
gc_case "128m with MODCRON_GC=g1" g1 --env MODCRON_HEAP=128m --env MODCRON_GC=g1
gc_case "512m with MODCRON_GC=serial" serial --env MODCRON_HEAP=512m --env MODCRON_GC=serial
# a collector the user chose in their own Java options wins; the entrypoint adds none (the JVM refuses two)
VC=$T/gc; sudo rm -rf "$VC"; mkdir -p "$VC"; chmod 777 "$VC"
startctr "$IMG" "$VC" "$T/gc.log" --env MODCRON_HEAP=128m --env JDK_JAVA_OPTIONS=-XX:+UseParallelGC; waitup || fail "a collector given in JDK_JAVA_OPTIONS: the server did not start"
grep -a -q '^modcron: collector: -XX:+UseParallelGC (from your Java options' "$T/gc.log" || fail "a collector given in JDK_JAVA_OPTIONS: the log line is missing (got: $(grep -a '^modcron: collector' "$T/gc.log"))"
case "$(jcmd)" in *UseSerialGC*|*UseG1GC*) fail "the entrypoint added a collector beside the user's own" ;; esac
stopsrv; sleep 2
cb=$($S from "$IMG" | tail -1); CTRS+=("$cb"); out=$(timeout 60 $S run --isolation chroot --network host --env MODCRON_GC=shenandoah --volume "$T/gc:/data" "$cb" -- /opt/modcron/entrypoint.sh 2>&1)
printf '%s\n' "$out" | grep -q "MODCRON_GC='shenandoah' is not serial or g1" || fail "a wrong MODCRON_GC was not refused in words"
echo "collector: Serial under a 256 MB heap, G1 from 256 MB, MODCRON_GC overrides both ways, a wrong value is refused; the class cache is in use under both"
# 8b. JIT compiler threads on a small heap (dev-lead 11 Dec): two at a heap of 256 MB or less, none added above, the user's own -XX:CICompilerCount wins
ci_case() {  # <name> <expect: two|none|user> <env args...>
  local name=$1 want=$2; shift 2
  VC=$T/gc; sudo rm -rf "$VC"; mkdir -p "$VC"; chmod 777 "$VC"
  startctr "$IMG" "$VC" "$T/gc.log" "$@"; waitup || fail "compiler threads case '$name': the server did not start"
  local jc; jc=$(jcmd)
  case "$want" in
    two) grep -a -q '^modcron: compiler threads: 2 (small heap' "$T/gc.log" || fail "compiler threads case '$name': the log line is missing"
         case "$jc" in *CICompilerCount=2*) ;; *) fail "compiler threads case '$name': the JVM has no -XX:CICompilerCount=2" ;; esac
         # the start line's smallest container follows the JVM's compiler-thread count (core 54eb091b on): at a 128 MB heap with two threads it says about 400 MB
         if [ "$name" = "heap 128m" ]; then
           sc=$(grep -a -o 'Smallest container for this heap: about [0-9]* MB' "$T/gc.log" | head -1 | sed 's/[^0-9]//g')
           if [ -n "$sc" ]; then [ "$sc" = 400 ] || fail "compiler threads case '$name': the start line says the smallest container is about $sc MB, expected about 400 MB with two compiler threads"; echo "smallest container at 128m with two compiler threads: about $sc MB (the start line)"
           else echo "smallest container line: not in this core (skipped)"; fi
         fi ;;
    none) grep -a -q '^modcron: compiler threads' "$T/gc.log" && fail "compiler threads case '$name': a line (and a setting) where the heap is above 256 MB"
         case "$jc" in *CICompilerCount*) fail "compiler threads case '$name': -XX:CICompilerCount added above 256 MB" ;; esac ;;
    user) grep -a -q '^modcron: compiler threads: 4 (from your Java options' "$T/gc.log" || fail "compiler threads case '$name': the user's own setting is not said in the log"
         case "$jc" in *CICompilerCount*) fail "compiler threads case '$name': the entrypoint added its own beside the user's" ;; esac ;;
  esac
  stopsrv; sleep 2
}
ci_case "heap 128m" two --env MODCRON_HEAP=128m
ci_case "heap 256m" two --env MODCRON_HEAP=256m
ci_case "heap 512m" none --env MODCRON_HEAP=512m
ci_case "128m, the user's own count" user --env MODCRON_HEAP=128m --env JDK_JAVA_OPTIONS=-XX:CICompilerCount=4
echo "compiler threads: 2 at a heap of 256 MB or less, none added above, the user's own -XX:CICompilerCount kept"
cleanup; sudo rm -rf "$T"/fresh "$T"/upgrade "$T"/ro "$T"/cc
if [ -n "${SMOKE_ALLOW_E2E_RED:-}" ]; then
  if [ -n "${known:-}" ]; then echo "SMOKE OK, but it ran with ONE ALLOWED RED (SMOKE_ALLOW_E2E_RED=$SMOKE_ALLOW_E2E_RED): that red SHOWED: $red"
  else echo "SMOKE OK; it ran with one allowed red (SMOKE_ALLOW_E2E_RED=$SMOKE_ALLOW_E2E_RED) and that red did NOT show: every browser check passed"; fi
else echo "SMOKE OK"; fi
