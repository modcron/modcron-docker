#!/bin/bash
# Pushes a built image (manifest list, amd64 + arm64) to ghcr.io under TAG and the moving tag (edge, or MOVING=bleeding). Only on an explicit instruction naming the commit.
#   SHORT=0e2a1aa [TAG=edge-0e2a1aa-r2] ./push-edge.sh      (bleeding: TAGBASE=<local tag> TAG=<immutable tag> MOVING=bleeding ./push-edge.sh)   (needs: sudo buildah login ghcr.io with a write:packages token)
# A tag naming a commit is never moved: a rebuild of the same core commit gets TAG=edge-<short>-r<n>.
set -euo pipefail
S="sudo buildah --storage-driver vfs"
TAGBASE=${TAGBASE:-${SHORT:+edge-$SHORT}}; TAGBASE=${TAGBASE:?SHORT=<core short hash> or TAGBASE=<the local image tag (the build number)>}   # the local image (build-edge.sh)
REPO=${REPO:-ghcr.io/modcron/modcron}     # the package to push to
MOVING=${MOVING-edge}             # the tag that moves: edge, or bleeding; MOVING= (empty) pushes the number tag only (the cut: promote.sh moves the channels)
SRC=localhost/modcron:$TAGBASE
TAG=${TAG:-$TAGBASE}
if [ "$TAG" != "$MOVING" ] && sudo skopeo inspect --raw "docker://$REPO:$TAG" >/dev/null 2>&1; then
  echo "$REPO:$TAG exists already: a commit tag is never moved (use TAG=...-r<n>)" >&2; exit 1; fi
DIGESTS=${DIGESTS:-$HOME/build/edge}; mkdir -p "$DIGESTS"
EXTRA_TAGS=${EXTRA_TAGS:-}
# EXTRA_TAGS="0.3.0-rc1": further tags that name this build and never move (refused when one exists already)
for t in $EXTRA_TAGS; do
  if sudo skopeo inspect --raw "docker://$REPO:$t" >/dev/null 2>&1; then echo "$REPO:$t exists already: a tag is never moved" >&2; exit 1; fi
done
# A moving tag only moves UP the line of build numbers : a cut's number may be published after a newer bleeding
# build, and then it must not take `bleeding` back. PULL_BACK=1 is for promote.sh --pull-back's sake only, never set here by a build.
if [ -n "$MOVING" ] && [[ "$TAG" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && [ "${PULL_BACK:-0}" != 1 ]; then
  key() { python3 -c 'import sys;print("%020d.%020d.%020d" % tuple(int(x) for x in sys.argv[1].split(".")))' "$1"; }
  CUR=$(sudo skopeo inspect "docker://$REPO:$MOVING" 2>/dev/null | python3 -c 'import sys,json;print((json.load(sys.stdin).get("Labels") or {}).get("org.opencontainers.image.version",""))' 2>/dev/null || true)
  if [[ "$CUR" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] && [[ "$(key "$TAG")" < "$(key "$CUR")" ]]; then
    echo "$MOVING is at $CUR, newer than $TAG: pushing $TAG as its own tag only, $MOVING stays"; MOVING=""
  fi
fi
for tag in "$TAG" $EXTRA_TAGS ${MOVING:+"$MOVING"}; do
  $S manifest push --all --format v2s2 --digestfile "$DIGESTS/digest-$tag" "$SRC" "docker://$REPO:$tag"
  echo "pushed $REPO:$tag $(cat "$DIGESTS/digest-$tag")"
done
