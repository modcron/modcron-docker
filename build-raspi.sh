#!/bin/bash
# Builds the Modcron Raspberry Pi image (arm64) on top of the edge image of the SAME build. Pushes nothing.
#   BASE=<the local arm64 edge image of this build> ./build-raspi.sh      (RASPI_JARS=<folder with the released jars + RELEASES> only to override the "pi" lines of bundled-plugins.txt)
# The base is the edge image of the same build (read from its own files and labels). COPY-only, like the edge image.
#
# RASPI_JARS holds one released jar per plugin, named <plugin id>.jar, and RELEASES (lines "<plugin id> <repo> <tag> <sha256>"):
# the sha256 is the one the release publishes; the build refuses a jar that differs.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
BASE=${BASE:?BASE=<the arm64 edge image of this build, e.g. ghcr.io/modcron/modcron:edge-<core7>>}
WORK=${WORK:-$HOME/build/raspi}
# the Pi image's extra jars are the "pi" lines of bundled-plugins.txt (released jars, sha256 checked), fetched here unless RASPI_JARS names a folder of them
if [ -z "${RASPI_JARS:-}" ]; then "$HERE/fetch-plugins.sh" "$WORK/raspi-jars" --tier pi > /dev/null || { echo "fetch-plugins.sh failed" >&2; exit 1; }; RASPI_JARS=$WORK/raspi-jars; fi
IMAGE=${IMAGE:-localhost/modcron}
S="sudo buildah --storage-driver vfs"
CTX=$WORK/ctx-raspi
say() { printf '\n==> %s\n' "$*"; }

say "read the base image ($BASE)"
$S pull --override-arch arm64 "$BASE" > /dev/null 2>&1 || true
c=$($S from --platform linux/arm64 "$BASE" | tail -1); m=$($S mount "$c")
rm -rf "$CTX"; mkdir -p "$CTX/raspi-plugins"
sudo cp "$m/opt/modcron/plugins/known-image-plugins.sha256" "$CTX/base-known.sha256"
sudo cp "$m/opt/modcron/plugins/plugins.json" "$CTX/base-plugins.json" 2>/dev/null || true   # the base image's manifest of its plugins (images from this release on carry one)
sudo cp "$m/opt/modcron/KNOWN-ISSUES.txt" "$CTX/base-known-issues.txt"
sudo cp "$m/opt/modcron/THIRD-PARTY-NOTICES" "$CTX/base-notices"; sudo cp -r "$m/opt/modcron/licenses" "$CTX/base-licenses"
sudo chown -R "$(id -u):$(id -g)" "$CTX"/base-*
$S umount "$c" > /dev/null; $S rm "$c" > /dev/null
CORE_FULL=$($S inspect "$BASE" | python3 -c 'import sys,json;d=json.load(sys.stdin);L=d["OCIv1"]["config"]["Labels"];print(L["com.modcron.core.revision"])')
PLUGIN_REVS=$($S inspect "$BASE" | python3 -c 'import sys,json;d=json.load(sys.stdin);print(d["OCIv1"]["config"]["Labels"]["com.modcron.plugins.revisions"])')
CORE_SHORT=${CORE_FULL:0:7}
# a numbered base (label com.modcron.build-number, e.g. 0.3.200): the Pi image is <number>-raspi (promote.sh moves edge-raspi onto it); an unnumbered base: edge-raspi-<core7>
NUM=$($S inspect "$BASE" | python3 -c 'import sys,json;d=json.load(sys.stdin);print((d["OCIv1"]["config"].get("Labels") or {}).get("com.modcron.build-number",""))' 2>/dev/null || true)
TB=${TAGBASE:-${NUM:+$NUM-raspi}}; TB=${TB:-edge-raspi-$CORE_SHORT}
# The hardware plugins that may use native code: only those that say they need it
NATIVE_IDS=${NATIVE_IDS:-modcron-nodes-gpio}

say "stage the context ($CTX)"
while read -r id repo tag sha; do
  case "$id" in ''|'#'*) continue ;; esac
  jar=$RASPI_JARS/$id.jar
  [ -f "$jar" ] || { echo "missing $jar" >&2; exit 1; }
  [ "$(sha256sum "$jar" | cut -d' ' -f1)" = "$sha" ] || { echo "$jar does not match the released sha256 $sha" >&2; exit 1; }
  pid=$(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Id: //p')
  [ "$pid" = "$id" ] || { echo "$jar declares plugin id '$pid', not '$id'" >&2; exit 1; }
  cp "$jar" "$CTX/raspi-plugins/$id.jar"
  # the label names the commit of the release tag, as every label of the image does (the peeled tag for an annotated one)
  refs=$(git ls-remote "https://github.com/modcron/$repo.git" "refs/tags/$tag" "refs/tags/$tag^{}")
  commit=$(printf '%s\n' "$refs" | awk '/\^\{\}$/ {print $1; exit}'); [ -n "$commit" ] || commit=$(printf '%s\n' "$refs" | awk '{print $1; exit}')
  case "$commit" in [0-9a-f]???????????????????????????????????????) ;; *) echo "cannot resolve the commit of $repo $tag" >&2; exit 1 ;; esac
  PLUGIN_REVS="$PLUGIN_REVS $repo@$commit"
done < "$RASPI_JARS/RELEASES"
# The manifest of the plugins in the image (/opt/modcron/plugins/plugins.json): the base image's list plus the added jars (starter set), from the exact files;
# a base without a manifest (older images) gets none, so every jar counts as before. The build fails if the base has one and the merge does not work.
if [ -s "$CTX/base-plugins.json" ]; then
  python3 "$HERE/plugins-manifest.py" "$CTX/raspi-plugins" "$TB" "" "$CTX/base-plugins.json" || { echo "plugins.json could not be written" >&2; exit 1; }
  [ -s "$CTX/raspi-plugins/plugins.json" ] || { echo "plugins.json is missing from the context" >&2; exit 1; }
fi
rm -f "$CTX/base-plugins.json"
# The checksum list of the base's plugins plus the added jars, from the exact files
( cat "$CTX/base-known.sha256"; for j in "$CTX"/raspi-plugins/*.jar; do echo "$(sha256sum "$j" | cut -d' ' -f1) ${j##*/}"; done ) | sort -u > "$CTX/raspi-plugins/known-image-plugins.sha256"
# the repository's list learns the added jars too (so a later image can tell its own copy from a user's)
( cat "$HERE/known-plugin-sha256.txt"; for j in "$CTX"/raspi-plugins/*.jar; do echo "$(sha256sum "$j" | cut -d' ' -f1) ${j##*/}"; done ) | sort -u > "$CTX/known.tmp" && cp "$CTX/known.tmp" "$HERE/known-plugin-sha256.txt"
rm -f "$CTX/known.tmp" "$CTX/base-known.sha256"

printf '%s\n' "# Plugins that may use native code while the operator has set modcron.plugins.native-access nowhere" ${NATIVE_IDS//,/ } > "$CTX/NATIVE-ACCESS-PREALLOWED"
cp "$HERE/raspi/raspi-entrypoint.sh" "$CTX/"
echo "$TB" > "$CTX/IMAGE-TAG"   # the Pi image's own tag (the server shows it); LAUNCHER-ENV stays the base image's
# Known issues: the base's file plus one raspi paragraph (raspi/known-issues-raspi.txt)
{ cat "$CTX/base-known-issues.txt"; sed 's/\*\*//g' "$HERE/raspi/known-issues-raspi.txt"; } > "$CTX/KNOWN-ISSUES.txt"; rm "$CTX/base-known-issues.txt"
# Third-party notices: the base image's (complete for its own jars) plus those of the added jars, taken from the jars themselves (notices/jar-notices.py:
# the build fails when a jar has no NOTICE, or an embedded library has no licence text)
mv "$CTX/base-notices" "$CTX/THIRD-PARTY-NOTICES"; mv "$CTX/base-licenses" "$CTX/licenses"
python3 "$HERE/notices/jar-notices.py" "$CTX/raspi-plugins" "$CTX" "" || { echo "the notices of an added plugin jar failed (see above)" >&2; exit 1; }
for id in $(ls "$CTX/raspi-plugins" | grep '\.jar$' | sed 's/\.jar$//'); do grep -q "$id" "$CTX/THIRD-PARTY-NOTICES" || { echo "THIRD-PARTY-NOTICES does not mention $id" >&2; exit 1; }; done
rm -rf "$CTX/base-notices" "$CTX/base-licenses"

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
# EXPORT_TAR=<file>: also write the arm64 image as a docker-archive (for `docker load` on a Pi), e.g. for a test before anything is published
if [ -n "${EXPORT_TAR:-}" ]; then rm -f "$EXPORT_TAR"; $S push "$IMAGE:$TB-arm64" "docker-archive:$EXPORT_TAR:$IMAGE:$TB"; echo "exported $EXPORT_TAR"; fi
