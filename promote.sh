#!/bin/bash
# Moves a channel (bleeding, edge, latest) onto a published build number, by digest: the image is the very one that was tested.
#   promote.sh bleeding|edge|latest <number> [--main] [--early] [--first-list] [--attest "<text>"] [--reason "<text>"]
#   --first-list: only for the very first list of moves: without a published list to look up, edge/latest moves only with it
#   promote.sh --pull-back edge|latest <number> --reason "<text>"      (only on the maintainers' explicit word)
#   Moving edge up (not a pull-back, not DRY) also needs PROMOTE_CONDITIONS=<folder> with a fresh file `passed` naming the number.
# A channel only moves UP; a lower number is refused unless --pull-back. DRY=1 prints what it would do and changes nothing.
#   edge   : the number's image exists, holds amd64 AND arm64, its label says that number, and known-issues/<number>.txt is
#            committed here. Tags v<number> on modcron-core and modcron-ui (the commits named by the image's labels).
#   latest : (before 1.0, the 0.x beta: only with an attestation naming the number, given with --attest "<the note>" and recorded; from 1.0 the full rules below)
#            the number was edge before (tag v<number> in modcron-core); known-issues
#            and release-notes/<number>.md exist; --attest "<the four conditions the maintainer attests>" is required (it goes whole into the log
#            line); --early (a critical fix before the days of use) also needs --reason.
#   latest also needs PROMOTE_CONDITIONS=<folder> with a fresh file `latest-passed` naming the number (the lock: written by the guard that checked the
#            facts of that number; no file, another number or an old one: refused). From 1.0 `latest` takes the monthly version (YY.M.0); another number only
#            with --early --reason. --pull-back is never locked.
#   --main : also fast-forward `main` of core, ui and the bundled plugin repos to the commits the image holds (refused if main is
#            not an ancestor). Without it, main is moved as the cut does today.
# edge-raspi / latest-raspi follow: onto <number>-raspi when that image exists. Log: $STATE/promotions.log
# and $STATE/channels.json, published as an asset of the release `channels` in modcron/marketplace (the statistics server joins its numbers to it).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-ghcr.io/modcron/modcron}
STATE=${PROMOTE_STATE:-$HOME/build/promote}; mkdir -p "$STATE"
GH=${GH:-https://github.com/modcron}
SK=${SKOPEO:-sudo skopeo}
DRY=${DRY:-0}
die() { echo "promote: $*" >&2; exit 1; }
run() { if [ "$DRY" = 1 ]; then echo "DRY: $*"; else "$@"; fi; }
PULL=0; MAIN=0; EARLY=0; FIRST=0; ATTEST=""; REASON=""; ARGS=()
while [ $# -gt 0 ]; do case "$1" in
  --pull-back) PULL=1; shift;; --main) MAIN=1; shift;; --early) EARLY=1; shift;; --first-list) FIRST=1; shift;;
  --attest) ATTEST=${2:?--attest needs text}; shift 2;; --reason) REASON=${2:?--reason needs text}; shift 2;;
  -*) die "unknown option $1";; *) ARGS+=("$1"); shift;; esac; done
CH=${ARGS[0]:-}; N=${ARGS[1]:-}
case "$CH" in bleeding|edge|latest) ;; *) die "usage: promote.sh bleeding|edge|latest <number> [options] (see the top of this file)";; esac
[[ "$N" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || die "'$N' is not a build number like 0.3.200"
if [ "$CH" = latest ] && [ "$PULL" = 0 ] && [ "${N%%.*}" -ge 1 ] && [ "${N##*.}" != 0 ] && [ "$EARLY" != 1 ]; then
  die "latest takes the monthly version (YY.M.0); for an earlier move use --early with --reason"   # the .0 rule (from 1.0)
fi
if [ "$CH" = latest ] && [ "$PULL" = 0 ] && [ "$EARLY" = 1 ] && [ -z "$REASON" ]; then die "--early needs --reason \"...\""; fi
# The state of the moves must be at least as long as the published list: stop BEFORE any tag moves when it is not (a state folder that was lost would start a new list and replace the published one).
state_check() {
  [ "$CH" = bleeding ] && return 0
  local tmp pub; tmp=$(mktemp -d); pub="$tmp/published.json"; local repo=${CHANNELS_REPO:-modcron/marketplace}
  if gh release view channels -R "$repo" >/dev/null 2>&1; then
    gh release download channels -R "$repo" -p channels.json -D "$tmp" --clobber >/dev/null 2>&1 && [ -s "$tmp/channels.json" ] && mv "$tmp/channels.json" "$pub" || { rm -rf "$tmp"; die "the published list of moves (release channels in $repo) exists but cannot be read: not moving anything"; }
    if [ "$FIRST" = 1 ] && python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if (d.get("moves") or d.get("sequence")) else 1)' "$pub" 2>/dev/null; then rm -rf "$tmp"; die "--first-list was given but a published list of moves exists: not moving anything"; fi
  elif [ "$FIRST" = 1 ]; then pub=   # the caller says this is the first list: no published list to compare with
  else rm -rf "$tmp"; die "the published list of moves (release channels in $repo) cannot be looked up (no release, no network, or not logged in): not moving anything. Only the first list ever may go on without it: --first-list"; fi
  python3 - "$STATE/channels.json" "$pub" <<'PY' || { rm -rf "$tmp"; exit 1; }
import json, os, sys
state, pub = sys.argv[1], sys.argv[2]
def bad(msg): print("promote: " + msg + ": not moving anything", file=sys.stderr); sys.exit(1)
if not pub: sys.exit(0)                      # no published list yet: the first one
try: p = json.load(open(pub)); pm = p["moves"]; ps = int(p["sequence"])
except Exception as e: bad("the published list of moves cannot be understood (%s)" % str(e)[:60])
if not os.path.exists(state):
    if pm or ps: bad("the state folder has no channels.json but the published list has %d moves (sequence %d)" % (len(pm), ps))
    sys.exit(0)
try: d = json.load(open(state)); dm = d["moves"]; ds = int(d["sequence"])
except Exception as e: bad("the state's channels.json cannot be read (%s)" % str(e)[:60])
if ds < ps: bad("the state's sequence %d is lower than the published %d" % (ds, ps))
if dm[:len(pm)] != pm: bad("the state's list does not contain every move of the published list, in order")
PY
  rm -rf "$tmp"
}
state_check
key() { python3 -c 'import sys;print("%020d.%020d.%020d" % tuple(int(x) for x in sys.argv[1].split(".")))' "$1"; }
labels() { $SK inspect "docker://$1" 2>/dev/null | python3 -c 'import sys,json;d=json.load(sys.stdin);[print(k+"="+v) for k,v in (d.get("Labels") or {}).items()]'; }
digest() { $SK inspect --format '{{.Digest}}' "docker://$1" 2>/dev/null; }

$SK inspect --raw "docker://$REPO:$N" >/dev/null 2>&1 || die "$REPO:$N does not exist"
NEWDIG=$(digest "$REPO:$N"); [ -n "$NEWDIG" ] || die "cannot read the digest of $REPO:$N"
LAB=$(labels "$REPO:$N"); LVER=$(sed -n 's/^org.opencontainers.image.version=//p' <<<"$LAB")
[ "$LVER" = "$N" ] || die "$REPO:$N says its version is '$LVER', not $N (a mistagged image is never promoted)"
CORE_REV=$(sed -n 's/^com.modcron.core.revision=//p' <<<"$LAB"); UI_REV=$(sed -n 's/^com.modcron.ui.revision=//p' <<<"$LAB")
PLUGIN_REVS=$(sed -n 's/^com.modcron.plugins.revisions=//p' <<<"$LAB")
core_tagged() { [ -n "$(git ls-remote "$GH/modcron-core.git" "refs/tags/v$N" 2>/dev/null)" ]; }
committed() { git -C "$HERE" ls-files --error-unmatch "$1" >/dev/null 2>&1; }

# the channel's number now (the version label of what it points at)
CUR=""; CURDIG=""
if $SK inspect --raw "docker://$REPO:$CH" >/dev/null 2>&1; then
  CURDIG=$(digest "$REPO:$CH"); CUR=$(labels "$REPO:$CH" | sed -n 's/^org.opencontainers.image.version=//p')
fi
CURKEY=""; [[ "$CUR" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && CURKEY=$(key "$CUR")   # an old image (0.3.0-SNAPSHOT) counts as lower than any number
if [ "$PULL" = 1 ]; then
  [ "$CH" != bleeding ] || die "bleeding is never pulled back by hand: the next build supersedes it"
  [ -n "$REASON" ] || die "--pull-back needs --reason \"...\""
  core_tagged || die "$N was never promoted (no tag v$N in modcron-core): a channel is pulled back only onto a number that was"
  [ -z "$CURKEY" ] || [[ "$(key "$N")" < "$CURKEY" ]] || die "--pull-back moves a channel to a LOWER number than it is at ($CUR); use it without --pull-back to move up"
else
  if [ -n "$CURKEY" ] && [[ "$(key "$N")" < "$CURKEY" || "$N" = "$CUR" ]]; then
    [ "$N" != "$CUR" ] || { echo "promote: $CH is at $N already"; exit 0; }
    die "$CH is at $CUR: it only moves up ($N is lower). Pulling back needs --pull-back --reason, on the maintainers' word"
  fi
fi

if [ "$PULL" = 0 ] && [ "$CH" = edge ] && [ "$DRY" != 1 ]; then
  # moving edge up needs the folder of conditions that its cut made (named by PROMOTE_CONDITIONS): a file `passed` holding this number and a recent time
  pn=""; pt=0; read -r pn pt < "${PROMOTE_CONDITIONS:-/nonexistent}/passed" 2>/dev/null || true
  [ "$pn" = "$N" ] && [[ "$pt" =~ ^[0-9]+$ ]] && [ $(( $(date +%s) - pt )) -lt 21600 ] || die "refused: conditions not met"
fi
if [ "$PULL" = 0 ] && [ "$CH" = latest ] && [ "$DRY" != 1 ]; then
  # moving latest up needs the same kind of file as edge, `latest-passed`, written only when the facts of this number were checked for latest
  pn=""; pt=0; read -r pn pt < "${PROMOTE_CONDITIONS:-/nonexistent}/latest-passed" 2>/dev/null || true
  [ "$pn" = "$N" ] && [[ "$pt" =~ ^[0-9]+$ ]] && [ $(( $(date +%s) - pt )) -lt 21600 ] || die "refused: conditions for latest not met"
fi
if [ "$PULL" = 0 ] && [ "$CH" != bleeding ]; then
  # multi-arch (an edge is amd64 + arm64; a bleeding build is amd64 only)
  $SK inspect --raw "docker://$REPO:$N" | python3 -c '
import sys,json
d=json.load(sys.stdin); a={m.get("platform",{}).get("architecture") for m in d.get("manifests",[])}
sys.exit(0 if {"amd64","arm64"} <= a else 1)' || die "$REPO:$N is not built for amd64 and arm64: only a cut build is promoted to $CH"
  committed "known-issues/$N.txt" || die "known-issues/$N.txt is missing or not committed: write it (an empty file with a # comment says none known) before moving $CH"
fi
if [ "$CH" = latest ] && [ "$PULL" = 0 ]; then
  core_tagged || die "$N was never edge (no tag v$N in modcron-core): latest takes only a number that was edge"
  if [ "${N%%.*}" -ge 1 ]; then
  committed "release-notes/$N.md" || die "release-notes/$N.md is missing or not committed"
  [ -n "$ATTEST" ] || die "latest needs --attest \"<the four conditions: >= 3 days as edge and on our production box; no known server-ending or data-losing fault; upgrade from the previous latest run with real data; release notes and docs true>\""
  if [ "$EARLY" = 1 ]; then [ -n "$REASON" ] || die "--early needs --reason \"...\""; fi
  else   # the 0.x line (beta): latest moves only with an attestation naming the number, recorded; release notes and the 3-day rule start at 1.0
    [ -n "$ATTEST" ] || die "latest (0.x) needs --attest \"<a note naming the number, e.g. 'latest = $N'>\""
  fi
fi

WHO=${NUMBERS_BY:-$(id -un)}; NOW=$(date -u +%Y-%m-%dT%H:%M:%SZ)
move() { # move <tag> <from-number>
  run $SK copy --all --preserve-digests "docker://$REPO:$2" "docker://$REPO:$1"
  [ "$DRY" = 1 ] || [ "$(digest "$REPO:$1")" = "$(digest "$REPO:$2")" ] || die "$REPO:$1 does not have the digest of $2 after the copy"
}
move "$CH" "$N"
if [ "$CH" != bleeding ] && $SK inspect --raw "docker://$REPO:$N-raspi" >/dev/null 2>&1; then move "$CH-raspi" "$N-raspi"; fi

# tags v<number> on core and ui, only for a number that is promoted to edge (not for bleeding, not on a pull-back)
tag_commit() { # tag_commit <repo> <sha> <tag>
  local cache=$HOME/build/promote-cache/$1.git; [ -d "$cache" ] || { mkdir -p "$cache"; git init -q --bare "$cache"; }
  git -C "$cache" fetch -q "$GH/$1.git" "$2" || die "cannot fetch $2 of $1"
  local have; have=$(git ls-remote "$GH/$1.git" "refs/tags/$3^{}" "refs/tags/$3" | tail -1 | cut -f1)
  if [ -n "$have" ]; then [ "$have" = "$2" ] || [ "$(git -C "$cache" rev-parse -q --verify "$have^{commit}" 2>/dev/null)" = "$2" ] || die "tag $3 of $1 exists on another commit"; return 0; fi
  git -C "$cache" tag "$3" "$2"; run git -C "$cache" push -q "$GH/$1.git" "refs/tags/$3"; git -C "$cache" tag -d "$3" >/dev/null
}
if [ "$CH" = edge ] && [ "$PULL" = 0 ]; then
  [ -n "$CORE_REV" ] && [ "$CORE_REV" != unknown ] && tag_commit modcron-core "$CORE_REV" "v$N"
  [ -n "$UI_REV" ] && [ "$UI_REV" != unknown ] && tag_commit modcron-ui "$UI_REV" "v$N"
fi
if [ "$MAIN" = 1 ] && [ "$CH" = edge ] && [ "$PULL" = 0 ]; then
  for pin in "modcron-core@$CORE_REV" "modcron-ui@$UI_REV" $PLUGIN_REVS; do
    r=${pin%@*}; c=${pin#*@}; [ -n "$c" ] && [ "$c" != unknown ] || continue
    cache=$HOME/build/promote-cache/$r.git; [ -d "$cache" ] || { mkdir -p "$cache"; git init -q --bare "$cache"; }
    git -C "$cache" fetch -q "$GH/$r.git" "+refs/heads/main:refs/remotes/o/main" "$c" || die "cannot fetch $r"
    m=$(git -C "$cache" rev-parse refs/remotes/o/main)
    if [ "$m" = "$c" ]; then echo "main of $r is at $c already"; continue; fi
    git -C "$cache" merge-base --is-ancestor "$m" "$c" || die "main of $r ($m) is not an ancestor of $c: moved by hand? not touching it"
    run git -C "$cache" push -q "$GH/$r.git" "$c:refs/heads/main"
  done
fi

LINE="$NOW|$CH|$N|from ${CUR:-none} ${CURDIG:0:19}|to ${NEWDIG:0:19}|by $WHO|pull-back=$PULL early=$EARLY|reason: ${REASON:-none}|attest: ${ATTEST:-none}"
if [ "$DRY" = 1 ]; then echo "DRY: would log: $LINE"; exit 0; fi
echo "$LINE" | tee -a "$STATE/promotions.log"
# channels.json: the append-only list of moves of edge and latest (bleeding gets no entries: it is every number not promoted), published as the
# asset of the release `channels` in modcron/marketplace, which the statistics server fetches.
if [ "$CH" != bleeding ]; then
python3 - "$STATE/channels.json" "$CH" "$N" "$NOW" "$PULL" "$REASON" <<'PY'
import json, sys, os
p, ch, n, now, pull, _reason = sys.argv[1:]
d = json.load(open(p)) if os.path.exists(p) else {"format": 1, "sequence": 0, "moves": []}
m = {"channel": ch, "number": n, "at": now, "kind": "pull-back" if pull == "1" else "promote"}
# the reason goes only into the log (promotions.log), never into the published list
d["moves"].append(m); d["sequence"] += 1
json.dump(d, open(p, "w"), indent=1)
PY
  gh release view channels -R "${CHANNELS_REPO:-modcron/marketplace}" >/dev/null 2>&1 || gh release create channels -R "${CHANNELS_REPO:-modcron/marketplace}" --title channels --notes "The moves of the edge and latest channels (channels.json), written by promote.sh" >/dev/null
  gh release upload channels "$STATE/channels.json" --clobber -R "${CHANNELS_REPO:-modcron/marketplace}" >/dev/null && echo "published channels.json (sequence $(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["sequence"])' "$STATE/channels.json"))"
fi
