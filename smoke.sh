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
T=${SMOKE_DIR:-$HOME/build/smoke}; PORT=${SMOKE_PORT:-18750}; FLOW=$((PORT+1))
U=http://127.0.0.1:$PORT/api/v1
sudo rm -rf "$T"; mkdir -p "$T"
fail() { echo "SMOKE FAILED: $*"; cleanup; exit 1; }
CTRS=()
cleanup() { stopsrv; for c in "${CTRS[@]:-}"; do [ -n "$c" ] && $S rm "$c" >/dev/null 2>&1; done; return 0; }
stopsrv() { local p; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && sudo kill -TERM "$p" 2>/dev/null; done
  for _ in $(seq 1 40); do pgrep -x java >/dev/null || return 0; local any=""; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && any=1; done; [ -z "$any" ] && return 0; sleep 1; done; return 0; }
waitup() { for _ in $(seq 1 100); do [ "$(curl -s -o /dev/null -w '%{http_code}' $U/health)" = 200 ] && return 0; sleep 2; done; return 1; }
startctr() {  # <image> <volume dir> <log> [extra env...]
  local image=$1 vol=$2 log=$3; shift 3
  local c; c=$($S from "$image" | tail -1); CTRS+=("$c")
  # MUTATE='<shell>' changes the files of the class-cache test cases (run inside /opt/modcron/app of this container)
  if [ -n "${MUTATE:-}" ]; then local m; m=$($S mount "$c"); sudo bash -c "cd $m/opt/modcron/app && $MUTATE" >/dev/null 2>&1; fi
  ( timeout 1500 $S run --isolation chroot --network host --env MODCRON_PUBLIC_URL=http://127.0.0.1:$PORT "$@" --volume "$vol:/data" "$c" -- /opt/modcron/entrypoint.sh --server.port=$PORT --modcron.flow-listener-port=$FLOW > "$log" 2>&1 & )
}
key_of() { sudo cat "$1/first-access-key.txt" | tr -d '\n'; }
api() { curl -s -H "Authorization: Bearer $(key_of "$1")" "$U/$2"; }

# 1. a fresh volume
V1=$T/fresh; mkdir -p "$V1"; chmod 777 "$V1"
T0=$(date +%s.%N)
startctr "$IMG" "$V1" "$T/fresh.log"
waitup || fail "the image did not answer health on a fresh volume (log: $(grep -m1 -E 'modcron: .*(not|refus)|ERROR' "$T/fresh.log" | cut -c1-150))"
grep -q '^modcron: heap -Xmx' "$T/fresh.log" || fail "no heap line at start"
! grep -a -q '^modcron: class cache' "$T/fresh.log" || fail "the class cache is on by default (it must be off unless MODCRON_CLASS_CACHE=true)"
echo "start-up: health 200 after $(python3 -c "import time;print(round(time.time()-$T0,1))") s from the run command (this machine's load counts: compare runs, not machines); $(grep -a '^modcron: class cache' "$T/fresh.log" | sed 's/^modcron: class cache: //' | tr '\n' '|')"
[ "$(grep -c 'truffleattach' "$T/fresh.log")" = 0 ] || fail "the script engine's start-up warning (Truffle, 'truffleattach') is in the log: its cache folder is not writable"
echo "start: $(grep -m1 '^modcron: heap' "$T/fresh.log" | cut -c1-120)"
grep -m1 '^modcron: .*bleeding' "$T/fresh.log" | cut -c1-110
counts=$(api "$V1" server | python3 -c 'import sys,json;c=json.load(sys.stdin)["counts"];print(c["namespaces"],c["flows"],c["nodes"])' 2>/dev/null)
[ "$counts" = "2 3 7" ] || fail "the example flows are not there (namespaces flows nodes: '$counts')"
echo "fresh volume: healthy, examples there (2 namespaces, 3 flows, 7 nodes)"
# 1b. the image's own HEALTHCHECK follows the port the server was given (this run: --server.port=$PORT, not 8080)
HC=$($S inspect "$IMG" | python3 -c 'import sys,json;d=json.load(sys.stdin);t=(d.get("Docker",{}).get("config",{}).get("Healthcheck") or d.get("OCIv1",{}).get("config",{}).get("Healthcheck") or {}).get("Test") or [];print(t[-1] if len(t)>1 and t[0]=="CMD" else "")' 2>/dev/null)
[ -n "$HC" ] || fail "the image has no HEALTHCHECK command to test"
HCC=${CTRS[0]}
$S run --isolation chroot --network host "$HCC" -- bash -c "$HC" >/dev/null 2>&1 || fail "the HEALTHCHECK fails against the server on port $PORT"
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
if [ "$mk" = 404 ]; then echo "marketplace: not in this build (404), skipped"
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
dump_threads() {
  local p P="" k; for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline 2>/dev/null | grep -q -- "--server.port=$PORT" && P=$p; done
  [ -n "$P" ] || return 0; k=$(key_of "$V1")
  { for c in server draft running; do echo "GET /$c: $(curl -s -m 40 -o /dev/null -w '%{http_code} in %{time_total}s' -H "Authorization: Bearer $k" "$U/$c")"; done; } > "$T/after-failure.txt" 2>&1
  local jc; jc=$(command -v jcmd || ls /opt/java/*/bin/jcmd 2>/dev/null | head -1); [ -n "$jc" ] || return 0
  sudo "$jc" "$P" Thread.dump_to_file -format=text /tmp/smoke-threads.txt >/dev/null 2>&1 \
    && sudo cp "/proc/$P/root/tmp/smoke-threads.txt" "$T/threads.txt" 2>/dev/null && sudo chmod 644 "$T/threads.txt"
  echo "after the failure: $(tr '\n' ';' < "$T/after-failure.txt"); thread dump: $T/threads.txt" >&2
}
# 3. the UI's browser checks against this very server
E2E="$T/e2e"; mkdir -p "$E2E"
( cd "$UI" && MODCRON_URL="http://127.0.0.1:$PORT" MODCRON_KEY="$(key_of "$V1")" MODCRON_E2E_OUT="$E2E" timeout 900 npm run e2e ) > "$T/e2e.log" 2>&1
passed=$(sed -n 's/^ *\([0-9][0-9]*\) passed.*/\1/p' "$T/e2e.log" | tail -1); failed=$(sed -n 's/^ *\([0-9][0-9]*\) failed.*/\1/p' "$T/e2e.log" | tail -1)
[ -n "${passed:-}" ] && [ "${failed:-0}" = 0 ] || { dump_threads; fail "the UI browser checks: ${passed:-0} passed, ${failed:-?} failed ($(grep -m1 -E '✘|failed' "$T/e2e.log" | cut -c1-120))" ; }
echo "UI browser checks against the container: $passed passed"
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
# 7. the class cache: made on the first start of a container (by a short run of its own before the real server), kept in the container's
#    layer, used by every later start of that container; a killed making and every mismatch still start the server
runc() {  # <container> <log> [extra buildah run args]: a start in an existing container (its layer, and so its cache, is kept)
  local cc=$1 log=$2; shift 2
  ( timeout 900 $S run --isolation chroot --network host --env MODCRON_PUBLIC_URL=http://127.0.0.1:$PORT --env MODCRON_CLASS_CACHE=true "$@" --volume "$VC:/data" "$cc" -- /opt/modcron/entrypoint.sh --server.port=$PORT --modcron.flow-listener-port=$FLOW > "$log" 2>&1 & )
}
timed_up() { local t0=$(date +%s.%N); waitup || return 1; python3 -c "import time;print(round(time.time()-$t0,1))"; }
line() { grep -a -m1 "^modcron: class cache" "$1" | sed 's/^modcron: class cache: //'; }
VC=$T/cc; sudo rm -rf "$VC"; mkdir -p "$VC"; chmod 777 "$VC"
CA=$($S from "$IMG" | tail -1); CTRS+=("$CA")
T0=$(date +%s.%N); runc "$CA" "$T/cc1.log"; waitup || fail "class cache: the first start (making the cache) did not come up"; T1=$(python3 -c "import time;print(round(time.time()-$T0,1))")
grep -a -q '^modcron: class cache: being made' "$T/cc1.log" && grep -a -q '^modcron: class cache: in use' "$T/cc1.log" || fail "class cache: the first start did not say 'being made' and then 'in use' (got: $(grep -a 'class cache' "$T/cc1.log" | tr '\n' '|'))"
! grep -a -q -i '\[aot\]\|\[cds\]\|restricted method' "$T/cc1.log" || fail "class cache: JVM lines in the first start's log"
stopsrv; sleep 2
runc "$CA" "$T/cc2.log"; T2=$(timed_up) || fail "class cache: the second start did not come up"
[ "$(line "$T/cc2.log")" = "in use" ] && ! grep -a -q 'being made' "$T/cc2.log" || fail "class cache: the second start of the container did not just use it (got: $(line "$T/cc2.log"))"
stopsrv; sleep 2
runc "$CA" "$T/cc3.log" --env MODCRON_PLUGINS_NATIVE_ACCESS=ssh; waitup || fail "class cache: no start with a plugin named for native access"
[ "$(line "$T/cc3.log")" = "in use" ] && grep -a -q '^modcron: native access allowed for: ssh' "$T/cc3.log" || fail "class cache: not in use when the native-access setting names a plugin (got: $(line "$T/cc3.log"))"
stopsrv; sleep 2
echo "class cache: made on the first start ($T1 s to health, the making included), used by the restart ($T2 s), still used with a plugin named for native access"
# mismatch cases on the container that has a cache (its layer is changed from outside, as an image update or a damaged file would)
CM=$($S mount "$CA")
for cs in "truncated|truncate -s 50000000 cache/app.aot" "a lib jar altered|j=\$(ls app/lib/*.jar | head -1); cp \$j /tmp/x.jar; printf x >> /tmp/x.jar; cat /tmp/x.jar > \$j" "the server jar's time|touch -d 2030-01-01 app/modcron-server.jar"; do
  name=${cs%%|*}; snip=${cs#*|}; sudo bash -c "cd $CM/opt/modcron && $snip" >/dev/null 2>&1
  runc "$CA" "$T/cc4.log"; waitup || fail "class cache case '$name': the server did not start"
  grep -a -q "^modcron: class cache: not used" "$T/cc4.log" || fail "class cache case '$name': no plain 'not used' line (got: $(line "$T/cc4.log"))"
  ! grep -a -q -i '\[aot\]\|\[cds\]' "$T/cc4.log" || fail "class cache case '$name': the JVM's own [aot] lines are in the log"
  stopsrv; sleep 2
done
sudo rm -f "$CM/opt/modcron/cache/app.aot"; runc "$CA" "$T/cc5.log"; waitup || fail "class cache case 'deleted': the server did not start"
grep -a -q '^modcron: class cache: being made' "$T/cc5.log" || fail "class cache case 'deleted': it was not made again (got: $(line "$T/cc5.log"))"
stopsrv; sleep 2
# a container killed while the cache is being made: nothing usable is left, and the next start makes it again and starts fine
VC=$T/cc2d; sudo rm -rf "$VC"; mkdir -p "$VC"; chmod 777 "$VC"; CK=$($S from "$IMG" | tail -1); CTRS+=("$CK")
runc "$CK" "$T/cck1.log"
for _ in $(seq 1 120); do grep -a -q 'being made' "$T/cck1.log" 2>/dev/null && break; sleep 0.5; done; sleep 4
for p in $(pgrep -f '[A]OTCacheOutput'); do sudo kill -KILL "$p" 2>/dev/null; done
for p in $(pgrep -f '[c]lass-cache.sh'); do sudo kill -KILL "$p" 2>/dev/null; done
for p in $(pgrep -f '[o]pt/modcron/entrypoint.sh'); do sudo kill -KILL "$p" 2>/dev/null; done
sleep 3
runc "$CK" "$T/cck2.log"; waitup || fail "class cache: no start after a container was killed during the making"
grep -a -q '^modcron: class cache: being made' "$T/cck2.log" && grep -a -q '^modcron: class cache: in use' "$T/cck2.log" || fail "class cache: after a killed making the next start did not make it again (got: $(grep -a 'class cache' "$T/cck2.log" | tr '\n' '|'))"
stopsrv; sleep 2
echo "class cache: a restart uses it; truncated file, altered lib jar and changed jar time are ignored in one plain line with a normal start; a deleted cache is made again; a container killed while making it starts fine next time"
cleanup; sudo rm -rf "$T"/fresh "$T"/upgrade "$T"/ro "$T"/cc "$T"/cc2d
echo "SMOKE OK"
