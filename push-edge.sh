#!/bin/bash
# Pushes a built image (manifest list, amd64 + arm64) to ghcr.io under TAG and the moving tag (edge, or MOVING=bleeding). Only on an explicit instruction naming the commit.
#   SHORT=0e2a1aa [TAG=edge-0e2a1aa-r2] ./push-edge.sh      (bleeding: TAGBASE=<local tag> TAG=<immutable tag> MOVING=bleeding ./push-edge.sh)   (needs: sudo buildah login ghcr.io with a write:packages token)
# A tag naming a commit is never moved: a rebuild of the same core commit gets TAG=edge-<short>-r<n>.
set -euo pipefail
S="sudo buildah --storage-driver vfs"
TAGBASE=${TAGBASE:-edge-${SHORT:?SHORT=<core short hash> or TAGBASE=<the local image tag>}}   # the local image (build-edge.sh)
MOVING=${MOVING:-edge}             # the tag that moves: edge, or bleeding
SRC=localhost/modcron:$TAGBASE
TAG=${TAG:-$TAGBASE}
if [ "$TAG" != "$MOVING" ] && skopeo inspect --no-creds --raw "docker://ghcr.io/modcron/modcron:$TAG" >/dev/null 2>&1; then
  echo "ghcr.io/modcron/modcron:$TAG exists already: a commit tag is never moved (use TAG=...-r<n>)" >&2; exit 1; fi
DIGESTS=${DIGESTS:-$HOME/build/edge}; mkdir -p "$DIGESTS"
for tag in "$TAG" "$MOVING"; do
  $S manifest push --all --format v2s2 --digestfile "$DIGESTS/digest-$tag" "$SRC" "docker://ghcr.io/modcron/modcron:$tag"
  echo "pushed ghcr.io/modcron/modcron:$tag $(cat "$DIGESTS/digest-$tag")"
done
