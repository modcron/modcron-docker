#!/bin/bash
# A bleeding image: built from the development branch (`next`; a repository without one is taken at `main`), smoke-tested,
# pushed as ghcr.io/modcron/modcron:<build number> (0.3.200, ...) and :bleeding (which only moves up; push-edge.sh). Nothing is pushed when a check fails.
#   ./bleeding.sh            build, test, push          PUSH=0 ./bleeding.sh   build and test only
#   FORCE=1 ./bleeding.sh    build even when no repository head moved since the last bleeding build
#   CORE_SHA=<40 characters> REPO_SHAS="<repository>=<40 characters> ..." ./bleeding.sh   build named commits instead of the branch heads (CORE_BRANCH names the branch that holds the core commit)
#   HEADS_ONLY=1 ./bleeding.sh   print the heads that would be built and stop
# Prints one summary line starting "BLEEDING " at the end.
set -uo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${BLEEDING_WORK:-$HOME/build/bleeding}; STATE=$WORK/state; mkdir -p "$STATE"
exec 9>"$WORK/lock"; flock -n 9 || { echo "BLEEDING skipped: another bleeding build is running"; exit 3; }
GH=https://github.com/modcron
# Where bleeding goes: BLEEDING_REPO, or line 1 of $STATE/repo (line 2: "public" or "private"), e.g. ghcr.io/modcron/modcron or ghcr.io/modcron/modcron-bleeding.
# Unset: nothing is pushed (built and tested only). BLEEDING_PUBLIC=1 when the package is public (then the pull is checked anonymously).
REPO=${BLEEDING_REPO:-$(head -1 "$STATE/repo" 2>/dev/null)}; PUBLIC=${BLEEDING_PUBLIC:-$([ "$(sed -n 2p "$STATE/repo" 2>/dev/null)" = public ] && echo 1)}
[ -n "$REPO" ] || { PUSH=0; echo "no BLEEDING_REPO: this build is tested but will not be pushed"; }
REPOS="modcron-ui modcron-nodes modcron-nodes-microsoft modcron-nodes-google modcron-nodes-gowa modcron-node-api"
branch_of() { git ls-remote --exit-code --heads "$GH/$1.git" next >/dev/null 2>&1 && echo next || echo main; }
head_of() { case "$2" in v[0-9]*) git ls-remote "$GH/$1.git" "refs/tags/$2^{}" "refs/tags/$2" | tail -1 | cut -f1;; *) git ls-remote "$GH/$1.git" "refs/heads/$2" | cut -f1;; esac; }
# The Node API: the release core names (modcron.node-api.version in its pom.xml) when that is a release with a tag, else the branch as for the others
# (a Node API `next` may already be on the following version while core still names the previous release).
napi_ref() {
  local cbr=$1 chash=$2 v t; t=$(mktemp -d)
  if git clone -q --depth 1 --branch "$cbr" "$GH/modcron-core.git" "$t/c" 2>/dev/null; then
    v=$(sed -n 's:.*<modcron.node-api.version>\(.*\)</modcron.node-api.version>.*:\1:p' "$t/c/pom.xml" | head -1)
    case "$v" in ''|*SNAPSHOT*) ;; *) [ -n "$(head_of modcron-node-api "v$v")" ] && { rm -rf "$t"; echo "v$v"; return; };; esac
  fi
  rm -rf "$t"; branch_of modcron-node-api
}
die() { n=$(( $(cat "$STATE/fails" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$STATE/fails"; echo "BLEEDING FAILED ($n in a row): $*"; exit 1; }
cb=${CORE_BRANCH:-$(branch_of modcron-core)}; CORE=$(head_of modcron-core "$cb")   # CORE_BRANCH: a test build of another core branch (with its own BLEEDING_WORK, PUSH=0); [ -n "$CORE" ] || die "cannot read modcron-core"
if [ -n "${CORE_SHA:-}" ]; then [[ "$CORE_SHA" =~ ^[0-9a-f]{40}$ ]] || die "CORE_SHA must be 40 hex characters"; CORE=$CORE_SHA; fi   # a named commit instead of the branch head
sha_of() { for kv in ${REPO_SHAS:-}; do [ "${kv%%=*}" = "$1" ] && echo "${kv#*=}"; done; }
HEADS="core@$cb:$CORE"; PINS=""
NAPI_REF=$(napi_ref "$cb" "$CORE"); ref_of() { if [ "$1" = modcron-node-api ]; then echo "$NAPI_REF"; else branch_of "$1"; fi; }
for r in $REPOS; do b=$(ref_of $r); h=$(head_of $r $b); ns=$(sha_of $r); if [ -n "$ns" ]; then [[ "$ns" =~ ^[0-9a-f]{40}$ ]] || die "the sha for $r must be 40 hex characters"; h=$ns; fi; [ -n "$h" ] || die "cannot read $r"; HEADS="$HEADS $r@$b:$h"; PINS="$PINS $r=$h"; done
[ "${HEADS_ONLY:-0}" != 1 ] || { echo "heads: $HEADS"; exit 0; }
if [ "${FORCE:-0}" != 1 ] && [ "$(cat "$STATE/last-heads" 2>/dev/null)" = "$HEADS" ]; then echo "BLEEDING skipped: no repository head moved since the last build"; exit 0; fi
# The build number: taken now (it is stamped into the jars and the UI, so it must be known before the build) by take-number.sh, which pushes a ref
# that cannot exist twice; a build that fails leaves a gap, never a reused number. A build that will not be pushed (PUSH=0, a test) takes none and
# says 0.3.0-dev, like a build from source.
TS=$(date -u +%Y%m%d-%H%M)
if [ "${PUSH:-1}" = 0 ] || [ -z "$REPO" ]; then NUMBER=""; TAGBASE=test-$TS-${CORE:0:7}
else NUMBER=$("$HERE/take-number.sh" "$CORE" "bleeding.sh on $(hostname): $HEADS"); rc=$?
  # 75: the daily numbers (version-line daily-from): the day's first build is the cut's; bleeding waits for it until 09:00 UTC
  if [ "$rc" = 75 ]; then echo "BLEEDING skipped: waiting for the day's first build (the cut's number)"; exit 0; fi
  [ "$rc" = 0 ] || die "no build number could be taken"; TAGBASE=$NUMBER; fi
echo "heads: $HEADS"; echo "tag: $TAGBASE"
# the checkouts: exactly the heads above
B=$WORK/b; sudo rm -rf "$B"; mkdir -p "$B"
git clone -q --branch "$cb" "$GH/modcron-core.git" "$B/modcron-core" || die "clone of modcron-core"
CD=$(ls -d "$B"/*/ | head -1); CD=${CD%/}   # the core checkout just made
git -C "$CD" cat-file -e "$CORE^{commit}" 2>/dev/null || git -C "$CD" fetch -q origin "$CORE" || die "cannot fetch the core commit $CORE"
git -C "$B/modcron-core" checkout -q --detach "$CORE" || die "checkout of modcron-core"
mkdir -p "$B/modcron-core/.build"
for r in $REPOS; do
  b=$(ref_of $r)
  git clone -q --branch "$b" "$GH/$r.git" "$B/modcron-core/.build/$r" || die "clone of $r"
  ns=$(sha_of $r); if [ -n "$ns" ]; then git -C "$CD/.build/$r" cat-file -e "$ns^{commit}" 2>/dev/null || git -C "$CD/.build/$r" fetch -q origin "$ns" || die "cannot fetch $ns of $r"; git -C "$CD/.build/$r" checkout -q --detach "$ns" || die "checkout of $r $ns"; fi
done
# the build (about 10 minutes): build-edge.sh in this repository
# no "rm -a": this script removes only the container it makes itself (by its id, below); a leftover of a crashed run is removed by hand, by id
WORK=$B CHANNEL=bleeding ARCHS=amd64 MODCRON_BUILD_NUMBER=$NUMBER TAGBASE=$TAGBASE CORE=$CORE PINS="${PINS# }" BUNDLED_SKIP=modcron-nodes-standard,modcron-nodes-microsoft,modcron-nodes-google,modcron-nodes-gowa "$HERE/build-edge.sh" > "$WORK/build.log" 2>&1 \
  || die "the build failed ($(grep -m1 -E 'rror|failed|unknown licen' "$WORK/build.log" | cut -c1-140))"
grep -q '^OK: every shipped component has a known licence' "$WORK/build.log" || die "the licence check did not pass"
# the layers: nothing private
c=""; trap '[ -z "$c" ] || sudo buildah --storage-driver vfs rm "$c" >/dev/null 2>&1' EXIT
c=$(sudo buildah --storage-driver vfs from localhost/modcron:$TAGBASE-amd64 | tail -1); m=$(sudo buildah --storage-driver vfs mount "$c")
bad=$(sudo find "$m/opt" "$m/data" \( -name .git -o -name settings.xml -o -name '*.key' -o -name .npmrc -o -name '.env' -o -name 'first-access*' \) 2>/dev/null | head -3)
tok=$(sudo buildah --storage-driver vfs inspect localhost/modcron:$TAGBASE-amd64 | grep -c -E 'gh[opsu]_[A-Za-z0-9]{30}|github_pat_')
sudo buildah --storage-driver vfs rm "$c" >/dev/null 2>&1; c=""   # removed once: the exit trap must not remove it again by NAME (a name is reused by the next container: it removed another run's container)
[ -z "$bad" ] && [ "$tok" = 0 ] || die "a private file or a token-shaped string is in the image ($bad)"
# the previous published bleeding image (else edge), for the upgrade start
PREV=${REPO:+$REPO:bleeding}; { [ -n "$PREV" ] && sudo skopeo inspect --raw "docker://$PREV" >/dev/null 2>&1; } || PREV=ghcr.io/modcron/modcron:edge
[ -f "$HOME/.modcron-installation-key.go" ] && export SMOKE_EXPECT_STATS_KEY=1   # a core that has installation statistics must then carry the key (smoke 1c)
OUT=$("$HERE/smoke.sh" localhost/modcron:$TAGBASE-amd64 "$B/modcron-core/.build/modcron-ui" "$PREV" 2>&1); echo "$OUT" | tail -12
echo "$OUT" | grep -q '^SMOKE OK' || die "the smoke test: $(echo "$OUT" | grep -m1 'SMOKE FAILED' | cut -c14-200)"
if [ "${PUSH:-1}" = 0 ]; then echo "BLEEDING built and tested, not pushed: $TAGBASE"; exit 0; fi
REPO=$REPO TAGBASE=$TAGBASE TAG=$TAGBASE MOVING=bleeding DIGESTS=$STATE "$HERE/push-edge.sh" 2>&1 | grep -E 'pushed|exists|rror' || die "the push failed"
DIG=$(cat "$STATE/digest-$TAGBASE")
# after the push: an anonymous pull of the number tag's digest (only when the package is public); :bleeding is not checked, it only moves up
if [ "$PUBLIC" = 1 ]; then
  path=${REPO#ghcr.io/}
  T=$(curl -s "https://ghcr.io/token?scope=repository:$path:pull&service=ghcr.io" | python3 -c 'import sys,json;print(json.load(sys.stdin)["token"])')
  GOT=$(curl -s -D- -o /dev/null -H "Authorization: Bearer $T" -H 'Accept: application/vnd.docker.distribution.manifest.list.v2+json' "https://ghcr.io/v2/$path/manifests/$TAGBASE" | grep -i docker-content-digest | tr -d '\r' | awk '{print $2}')
  [ "$GOT" = "$DIG" ] || die "pushed, but the anonymous pull of :$TAGBASE gives $GOT, not $DIG (the number tag is checked, not :bleeding, which only moves up)"
fi
echo "$HEADS" > "$STATE/last-heads"; echo 0 > "$STATE/fails"
echo "BLEEDING pushed: $TAGBASE = $DIG ; $HEADS"
