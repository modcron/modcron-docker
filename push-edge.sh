#!/bin/bash
# Pushes a built edge image (manifest list, amd64 + arm64) to ghcr.io as edge-<short> and edge. Only on an explicit instruction naming the commit.
#   SHORT=0e2a1aa [TAG=edge-0e2a1aa-r2] ./push-edge.sh   (needs: sudo buildah login ghcr.io with a write:packages token)
# A tag naming a commit is never moved: a rebuild of the same core commit gets TAG=edge-<short>-r<n>.
set -euo pipefail
SHORT=${SHORT:?SHORT=<core short hash>}
S="sudo buildah --storage-driver vfs"
SRC=localhost/modcron:edge-$SHORT
TAG=${TAG:-edge-$SHORT}
if [ "$TAG" != edge ] && skopeo inspect --no-creds --raw "docker://ghcr.io/modcron/modcron:$TAG" >/dev/null 2>&1; then
  echo "ghcr.io/modcron/modcron:$TAG exists already: a commit tag is never moved (use TAG=...-r<n>)" >&2; exit 1; fi
for tag in "$TAG" edge; do
  $S manifest push --all --format v2s2 --digestfile "$HOME/build/edge/digest-$tag" "$SRC" "docker://ghcr.io/modcron/modcron:$tag"
  echo "pushed ghcr.io/modcron/modcron:$tag $(cat "$HOME/build/edge/digest-$tag")"
done
