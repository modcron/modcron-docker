#!/bin/bash
# Fetches the released jars named in bundled-plugins.txt from their GitHub releases and checks each against the sha256 in the list.
#   ./fetch-plugins.sh <out-dir> [--tier image|pi] [--skip <plugin-id,plugin-id,...>] [--list <file>]
# Writes <out-dir>/<plugin id>.jar and <out-dir>/RELEASES ("<plugin id> <repo> <tag> <sha256>", the form build-raspi.sh reads), and prints one
# "<path>=<sha256>" per line (the RELEASE_JARS form build-edge.sh reads). --tier image = the standard image's jars, pi = only the Pi image's extra jars.
# Needs: gh (logged in with read access to the release assets) or curl, sha256sum.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${1:?out dir}; shift
TIER=image; SKIP=""; LIST=$HERE/bundled-plugins.txt
while [ $# -gt 0 ]; do case "$1" in --tier) TIER=$2; shift 2;; --skip) SKIP=$2; shift 2;; --list) LIST=$2; shift 2;; *) echo "unknown option $1" >&2; exit 2;; esac; done
case "$TIER" in image|pi) ;; *) echo "fetch-plugins: unknown tier '$TIER' (image or pi)" >&2; exit 2 ;; esac
mkdir -p "$OUT"; : > "$OUT/RELEASES"
while read -r id repo tag ver sha t; do
  case "$id" in ''|'#'*) continue ;; esac
  case "$t" in image|pi) ;; *) echo "fetch-plugins: $id: tier '$t' is neither image nor pi" >&2; exit 1 ;; esac
  [ "$t" = "$TIER" ] || continue
  case ",$SKIP," in *",$id,"*) continue ;; esac
  jar=$OUT/$id.jar; asset="$id-$ver.jar"
  if [ ! -f "$jar" ] || [ "$(sha256sum "$jar" | cut -d' ' -f1)" != "$sha" ]; then
    rm -f "$jar" "$OUT/$asset"
    if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then
      gh release download "$tag" -R "modcron/$repo" -p "$asset" -D "$OUT" --clobber >&2
    else
      curl -fsSL -o "$OUT/$asset" "https://github.com/modcron/$repo/releases/download/$(printf '%s' "$tag" | sed 's#/#%2F#g')/$asset" >&2
    fi
    mv -f "$OUT/$asset" "$jar"
  fi
  got=$(sha256sum "$jar" | cut -d' ' -f1)
  [ "$got" = "$sha" ] || { echo "fetch-plugins: $id $ver: the downloaded jar has sha256 $got, the list says $sha" >&2; exit 1; }
  pid=$(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Id: //p')
  pv=$(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Version: //p')
  [ "$pid" = "$id" ] && [ "$pv" = "$ver" ] || { echo "fetch-plugins: $jar says $pid $pv, the list says $id $ver" >&2; exit 1; }
  echo "$id $repo $tag $sha" >> "$OUT/RELEASES"
  echo "$jar=$sha"
done < "$LIST"
