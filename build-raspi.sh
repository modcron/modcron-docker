#!/bin/bash
# Builds the Modcron Raspberry Pi image (arm64) on top of the edge image of the SAME build. Pushes nothing.
#   BASE=<the local arm64 edge image of this build> RASPI_JARS=<folder with the released jars> ./build-raspi.sh
# Run after build-edge.sh (same WORK folder: it reuses that build's checkouts, build-info and notices). COPY-only, like the edge image.
#
# RASPI_JARS holds one released jar per plugin, named <plugin id>.jar, and RELEASES (lines "<plugin id> <repo> <tag> <sha256>"):
# the sha256 is the one the release publishes; the build refuses a jar that differs.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HOME/build/edge}
BASE=${BASE:?BASE=<the local arm64 edge image of this build>}
RASPI_JARS=${RASPI_JARS:?RASPI_JARS=<folder with the released jars and RELEASES>}
IMAGE=${IMAGE:-localhost/modcron}
S="sudo buildah --storage-driver vfs"
CTX=$WORK/ctx-raspi
say() { printf '\n==> %s\n' "$*"; }
[ -f "$WORK/build-info.txt" ] || { echo "no $WORK/build-info.txt: run build-edge.sh first" >&2; exit 1; }
CORE_FULL=$(sed -n 's/^core //p' "$WORK/build-info.txt"); CORE_SHORT=${CORE_FULL:0:7}
TB=${TAGBASE:-edge-raspi-$CORE_SHORT}
SRC=$WORK/modcron-core; B=$SRC/.build
PLUGIN_REVS=$(sed -n 's/^plugins //p' "$WORK/build-info.txt")
# The hardware plugins that may use native code: only those that say they need it
NATIVE_IDS=${NATIVE_IDS:-modcron-nodes-gpio}

say "stage the context ($CTX)"
rm -rf "$CTX"; mkdir -p "$CTX/raspi-plugins"
EXTRA_REPOS=""
while read -r id repo tag sha; do
  case "$id" in ''|'#'*) continue ;; esac
  jar=$RASPI_JARS/$id.jar
  [ -f "$jar" ] || { echo "missing $jar" >&2; exit 1; }
  [ "$(sha256sum "$jar" | cut -d' ' -f1)" = "$sha" ] || { echo "$jar does not match the released sha256 $sha" >&2; exit 1; }
  pid=$(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Id: //p')
  [ "$pid" = "$id" ] || { echo "$jar declares plugin id '$pid', not '$id'" >&2; exit 1; }
  cp "$jar" "$CTX/raspi-plugins/$id.jar"
  # the release's source at its tag, for the notices
  d=$B/$repo; [ -d "$d/.git" ] || git clone -q "https://github.com/modcron/$repo.git" "$d"
  git -C "$d" fetch -q --tags origin; git -C "$d" checkout -q --detach "$tag"
  PLUGIN_REVS="$PLUGIN_REVS $repo@$(git -C "$d" rev-parse HEAD)"; EXTRA_REPOS="$EXTRA_REPOS,$repo"
done < "$RASPI_JARS/RELEASES"
EXTRA_REPOS=${EXTRA_REPOS#,}
[ -n "$EXTRA_REPOS" ] || { echo "RELEASES lists no plugin" >&2; exit 1; }
# The checksum list of the base's plugins (made by build-edge.sh) plus the added jars, from the exact files
cp "$WORK/ctx/plugins/known-image-plugins.sha256" "$CTX/raspi-plugins/known-image-plugins.sha256.base"
( cat "$CTX/raspi-plugins/known-image-plugins.sha256.base"; for j in "$CTX"/raspi-plugins/*.jar; do echo "$(sha256sum "$j" | cut -d' ' -f1) ${j##*/}"; done ) | sort -u > "$CTX/raspi-plugins/known-image-plugins.sha256"
rm "$CTX/raspi-plugins/known-image-plugins.sha256.base"
# the repository's list learns the added jars too (so a later image can tell its own copy from a user's)
( cat "$HERE/known-plugin-sha256.txt"; for j in "$CTX"/raspi-plugins/*.jar; do echo "$(sha256sum "$j" | cut -d' ' -f1) ${j##*/}"; done ) | sort -u > "$CTX/known-plugin-sha256.txt"
cp "$CTX/known-plugin-sha256.txt" "$HERE/known-plugin-sha256.txt"

printf '%s\n' "# Plugins that may use native code while the operator has set modcron.plugins.native-access nowhere" ${NATIVE_IDS//,/ } > "$CTX/NATIVE-ACCESS-PREALLOWED"
cp "$HERE/raspi/raspi-entrypoint.sh" "$CTX/"

# Known issues: the edge's file of this build plus one raspi paragraph (raspi/known-issues-raspi.txt)
EDGE_KI=$WORK/ctx/KNOWN-ISSUES.txt
{ cat "$EDGE_KI"; echo; sed 's/\*\*//g' "$HERE/raspi/known-issues-raspi.txt"; } > "$CTX/KNOWN-ISSUES.txt"

say "third-party notices for the base's plugins and the added ones"
BASE_REPOS=$(sed -n 's/^plugins //p' "$WORK/build-info.txt" | tr ' ' '\n' | sed 's/@.*//' | paste -sd,)
NROOT=$WORK/notices-root-raspi; rm -rf "$NROOT" "$WORK/notices-out-raspi"; mkdir -p "$NROOT"
ln -s "$SRC" "$NROOT/modcron-core"; ln -s "$B/modcron-ui" "$NROOT/modcron-ui"
for r in ${BASE_REPOS//,/ } ${EXTRA_REPOS//,/ }; do ln -s "$B/$r" "$NROOT/$r"; done
MODCRON_ROOT=$NROOT NOTICES_OUT=$WORK/notices-out-raspi PLUGIN_REPOS="$BASE_REPOS,$EXTRA_REPOS" "$HERE/notices/notices.sh"
cp "$WORK/notices-out-raspi/THIRD-PARTY-NOTICES" "$CTX/"; cp -r "$WORK/notices-out-raspi/licenses" "$CTX/licenses"

say "check: nothing private in the context"
bad=$(find "$CTX" \( -name .git -o -name 'settings.xml' -o -name '*.key' -o -name '.npmrc' -o -name '.env' \) -print)
[ -z "$bad" ] || { echo "private files in context: $bad" >&2; exit 1; }
if grep -rIl -E 'gh[opsu]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}' "$CTX" 2>/dev/null; then echo "token-shaped string found" >&2; exit 1; fi
for j in "$CTX"/raspi-plugins/*.jar; do
  if unzip -p "$j" 2>/dev/null | grep -a -q -E 'gh[opsu]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{40,}'; then echo "token-shaped string in $j" >&2; exit 1; fi
done
ls -la "$CTX" "$CTX/raspi-plugins"

say "build arm64 (Docker format, so HEALTHCHECK is kept)"
$S bud --format docker --isolation chroot --network host --platform linux/arm64 \
  --build-arg BASE="$BASE" --build-arg PLUGIN_REVISIONS="$PLUGIN_REVS" \
  -f "$HERE/raspi/Containerfile" -t "$IMAGE:$TB-arm64" "$CTX"
$S manifest rm "$IMAGE:$TB" 2>/dev/null || true
$S manifest create "$IMAGE:$TB"
$S manifest add "$IMAGE:$TB" "containers-storage:$IMAGE:$TB-arm64"
say "done: $IMAGE:$TB (manifest list, one entry: arm64)"
