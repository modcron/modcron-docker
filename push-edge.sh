#!/bin/bash
# Pushes a built image (manifest list, amd64 + arm64) to ghcr.io under TAG and the moving tag (edge, or MOVING=bleeding). Only on an explicit instruction naming the commit.
#   SHORT=0e2a1aa [TAG=edge-0e2a1aa-r2] ./push-edge.sh      (bleeding: TAGBASE=<local tag> TAG=<immutable tag> MOVING=bleeding ./push-edge.sh)   (needs: sudo buildah login ghcr.io with a write:packages token)
# A tag naming a commit is never moved: a rebuild of the same core commit gets TAG=edge-<short>-r<n>.
set -euo pipefail
S="sudo buildah --storage-driver vfs"
TAGBASE=${TAGBASE:-edge-${SHORT:?SHORT=<core short hash> or TAGBASE=<the local image tag>}}   # the local image (build-edge.sh)
REPO=${REPO:-ghcr.io/modcron/modcron}     # the package to push to
MOVING=${MOVING:-edge}             # the tag that moves: edge, or bleeding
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
for tag in "$TAG" $EXTRA_TAGS "$MOVING"; do
  $S manifest push --all --format v2s2 --digestfile "$DIGESTS/digest-$tag" "$SRC" "docker://$REPO:$tag"
  echo "pushed $REPO:$tag $(cat "$DIGESTS/digest-$tag")"
done
