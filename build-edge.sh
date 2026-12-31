#!/bin/bash
# Builds the Modcron `edge` image (amd64 + arm64) from one modcron-core commit. Pushes nothing.
#   CORE=<commit> ./build-edge.sh
# Everything is built OUTSIDE the image (run.sh in a fresh clone); only the finished jars, the UI's files, the
# entrypoint and the example flows are copied in, so no token, settings.xml, .git or data directory reaches a layer.
# Needs: git, gh login with read access to the modcron repos, java, mvn, node/npm, unzip, sudo buildah.
set -euo pipefail
CORE=${CORE:?CORE=<modcron-core commit>}
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=${WORK:-$HOME/build/edge}
SRC=$WORK/modcron-core
DATA=$WORK/data          # run.sh's data directory: plugins are collected from it, nothing else
CTX=$WORK/ctx            # the build context: exactly what goes into the image
S="sudo buildah --storage-driver vfs"
IMAGE=${IMAGE:-localhost/modcron}
# CHANNEL=edge (default): the stable image; CHANNEL=bleeding: a build from the development branch. TAGBASE names the local
# image and manifest (default edge-<core7>). A bleeding build does not write the checksum list back into this repository.
CHANNEL=${CHANNEL:-edge}
# ARCHS: the architectures to build (default both; a bleeding build is amd64 only)
KNOWN_ISSUES_FILE=${KNOWN_ISSUES_FILE:-$HERE/known-issues.txt}
# The plugins in the image (run.sh names: standard, microsoft, google, gowa; not soar)
PLUGINS=${PLUGINS:-standard,microsoft,google,gowa}
repo_of() { [ "$1" = standard ] && echo modcron-nodes || echo "modcron-nodes-$1"; }
LICENSE_ID=${LICENSE_ID:-LicenseRef-Luumo-NonCommercial-Evaluation}

say() { printf '\n==> %s\n' "$*"; }

say "modcron-core at $CORE"
mkdir -p "$WORK"
[ -d "$SRC/.git" ] || git clone -q https://github.com/modcron/modcron-core "$SRC"
git -C "$SRC" fetch -q origin
git -C "$SRC" checkout -q --detach "$CORE"
CORE_FULL=$(git -C "$SRC" rev-parse HEAD); CORE_SHORT=${CORE_FULL:0:7}
[ "${#CORE}" != 40 ] || [ "$CORE_FULL" = "$CORE" ] || { echo "the core checked out is $CORE_FULL, not the named $CORE: nothing is compiled" >&2; exit 1; }   # a full commit named is the commit built
[ -z "$(git -C "$SRC" status --porcelain --untracked-files=no)" ] || { echo "modcron-core has local changes" >&2; exit 1; }

if [ "${SKIP_BUILD:-0}" != 1 ]; then
say "build everything with run.sh (other repos at their main), start once, stop"
rm -rf "$DATA"
# PINS="modcron-ui=<sha> modcron-nodes=<sha>": build those repos at those commits instead of their main head
# (needs an earlier build, so their checkouts exist in .build/; run.sh then runs with --no-update).
UPD=""
for pin in ${PINS:-}; do
  r=${pin%%=*}; c=${pin#*=}; d="$SRC/.build/$r"
  [ -d "$d/.git" ] || git clone -q "https://github.com/modcron/$r.git" "$d" || { echo "PINS: cannot clone $r" >&2; exit 1; }
  git -C "$d" fetch -q origin --tags; git -C "$d" checkout -q --detach "$c"; UPD=--no-update
done
( cd "$SRC" && MODCRON_PLUGINS="$PLUGINS" MODCRON_DATA_DIR="$DATA" MODCRON_PORT=18480 ./run.sh $UPD > "$WORK/run.log" 2>&1 ) &
RUNSH=$!
for i in $(seq 1 120); do
  curl -sf --max-time 3 http://localhost:18480/api/v1/health 2>/dev/null | grep -q '"up"' && break   # health, not a console line (the console format changed: modcron-console, 14 Dec)
  kill -0 $RUNSH 2>/dev/null || { tail -30 "$WORK/run.log"; echo "run.sh failed" >&2; exit 1; }
  sleep 5
done
curl -sf --max-time 3 http://localhost:18480/api/v1/health 2>/dev/null | grep -q '"up"' || { tail -30 "$WORK/run.log"; echo "server did not start" >&2; exit 1; }
# the java process whose command line names our data directory (never match by pattern on our own shell)
for p in $(pgrep -x java); do tr '\0' ' ' < /proc/$p/cmdline | grep -q -- "--modcron.data-dir=$DATA" && kill -TERM $p; done
wait $RUNSH 2>/dev/null || true
else say "SKIP_BUILD=1: using the artefacts already built in $SRC and $DATA"; fi

DOCKER_REV=$(git -C "$HERE" rev-parse HEAD)
[ -z "$(git -C "$HERE" status --porcelain --untracked-files=no -- . ":!known-plugin-sha256.txt")" ] || { echo "modcron-docker has uncommitted changes: commit and push first" >&2; exit 1; }
rev() { git -C "$1" rev-parse HEAD; }
B=$SRC/.build
UI_REV=$(rev "$B/modcron-ui")
NODE_API_REV=unknown; [ -d "$B/modcron-node-api/.git" ] && NODE_API_REV=$(rev "$B/modcron-node-api")
PLUGIN_REVS=""; PLUGIN_REPOS=""
for p in ${PLUGINS//,/ }; do r=$(repo_of "$p"); PLUGIN_REVS="$PLUGIN_REVS $r@$(rev "$B/$r")"; PLUGIN_REPOS="$PLUGIN_REPOS,$r"; done
PLUGIN_REVS=${PLUGIN_REVS# }; PLUGIN_REPOS=${PLUGIN_REPOS#,}
VERSION=$(unzip -p "$SRC"/modcron-server/target/modcron-server-*.jar META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Implementation-Version: //p')
VERSION=${VERSION:-$(cd "$SRC" && mvn -q -DforceStdout help:evaluate -Dexpression=project.version 2>/dev/null)}
# A numbered build (bleeding.sh and the cut's build): MODCRON_BUILD_NUMBER=0.3.57 was stamped by run.sh into
# the jars and the UI, so the jar must say that number, and it is what the label and the tag show.
NUMBER=${MODCRON_BUILD_NUMBER:-}
if [ -n "$NUMBER" ]; then
  # a stamped jar has no Implementation-Version, and Maven's project.version knows nothing of -Drevision: the jar's own
  # pom.properties is what says the stamp
  VERSION=$(unzip -p "$SRC"/modcron-server/target/modcron-server-*.jar META-INF/maven/com.modcron/modcron-server/pom.properties | tr -d '\r' | sed -n 's/^version=//p')
  [ "$VERSION" = "$NUMBER" ] || { echo "the server jar says version '$VERSION', not the build number $NUMBER it should have been stamped with" >&2; exit 1; }
fi
VERSION=${VERSION_LABEL:-$VERSION}   # e.g. VERSION_LABEL=0.3.0-rc1: the version the image label shows (the server jar is not rebuilt)

say "the collector rule: entrypoint against the test servers' ServerJvm"
NTJ=$(ls "$SRC"/modcron-node-testing/target/modcron-node-testing-*.jar 2>/dev/null | grep -v -E 'sources|tests|javadoc' | head -1)
if [ -n "$NTJ" ]; then "$HERE/check-server-jvm.sh" "$NTJ" || { rc=$?; [ $rc = 3 ] || { echo "the entrypoint's collector options differ from com.modcron.testing.ServerJvm (see above)" >&2; exit 1; }; }
else echo "check-server-jvm: no node-testing jar in the build: skipped"; fi
say "stage the build context"
rm -rf "$CTX"; mkdir -p "$CTX/plugins" "$CTX/data" "$CTX/examples"
SJAR=$(ls "$SRC"/modcron-server/target/modcron-server-*.jar | grep -v -E "original|sources|javadoc|tests" | head -1)
# unpacked here (the unpacking does not depend on the architecture): the thin jar and lib/, which the class cache needs at a fixed path
mkdir -p "$WORK/unpack" && cp "$SJAR" "$WORK/unpack/modcron-server.jar"   # the thin jar keeps the name of the jar it comes from
java -Djarmode=tools -jar "$WORK/unpack/modcron-server.jar" extract --destination "$CTX/app" > /dev/null || { echo "cannot unpack the server jar" >&2; exit 1; }
[ -f "$CTX/app/modcron-server.jar" ] || { echo "the unpacked server has no modcron-server.jar" >&2; exit 1; }
# Installation statistics: the ID key goes into the server jar as a resource (edge and bleeding images; not in a build without the key file, nor in a core
# that does not have the feature: the server is then keyless, "mc0-" IDs that are never sent). The key is read from a file in the builder's home (never a
# repository or a shared folder), mode 600; it is not printed anywhere. Done BEFORE the class cache is made (the cache is tied to the jar's size and time).
# The real key (~/.modcron-installation-key) is used only after the go-ahead: the file ~/.modcron-installation-key.go exists (dev-lead says when the feature may land);
# a STATS_KEY_FILE given in the environment (a test key) is used as it is.
# Bleeding gets it from the go-ahead of 11 Dec (dev-lead/Tim, stats-client's commit daf378d3 on next); `edge` only with STATS_EDGE=1 (from the nightly of 12 Dec on, dev-lead's word).
if [ -z "${STATS_KEY_FILE:-}" ]; then STATS_KEY_FILE=$HOME/.modcron-installation-key; [ -f "$HOME/.modcron-installation-key.go" ] || STATS_KEY_FILE=/nonexistent
  [ "$CHANNEL" = bleeding ] || [ "${STATS_EDGE:-0}" = 1 ] || STATS_KEY_FILE=/nonexistent; fi
STATS_RES=META-INF/modcron/installation-statistics.properties
JARLIST=$(unzip -l "$CTX/app/modcron-server.jar" 2>/dev/null)   # (a pipe into grep -q would fail under pipefail: unzip is cut off)
if ! grep -q 'com/modcron/server/statistics/InstallationStatistics.class' <<< "$JARLIST"; then
  echo "installation statistics: not in this core: no key resource"; STATS=no-feature
elif [ "$CHANNEL" != edge ] && [ "$CHANNEL" != bleeding ] && [ "$CHANNEL" != release ]; then echo "installation statistics: channel '$CHANNEL' gets no key"; STATS=no-channel
elif [ ! -f "$STATS_KEY_FILE" ]; then echo "installation statistics: no key file: the server stays keyless (mc0- IDs, never sent)"; STATS=no-key
else
  [ "$(stat -c %a "$STATS_KEY_FILE")" = 600 ] || { echo "the installation statistics key file must have mode 600" >&2; exit 1; }
  KEYB64=$(head -1 "$STATS_KEY_FILE" | tr -d ' \r\n'); [ "$(printf '%s' "$KEYB64" | base64 -d 2>/dev/null | wc -c)" = 32 ] || { echo "the installation statistics key file must hold 32 bytes as base64 on its first line" >&2; exit 1; }
  SR=$(mktemp -d "$WORK/stats.XXXXXX"); mkdir -p "$SR/META-INF/modcron"
  # STATS_NO_CHANNEL=1: a numbered build names no channel (it cannot know it will be promoted; the statistics server joins the number to its
  # channels). Only once the statistics server accepts a report without one (the statistics server's side) and the server's build-statistics code reads none.
  if [ "${STATS_NO_CHANNEL:-0}" = 1 ]; then ( umask 077; printf 'key.1=%s\n' "$KEYB64" > "$SR/$STATS_RES" )
  else ( umask 077; printf 'key.1=%s\nchannel=%s\n' "$KEYB64" "${STATS_CHANNEL:-$CHANNEL}" > "$SR/$STATS_RES" ); fi
  ( cd "$SR" && jar uf "$CTX/app/modcron-server.jar" "$STATS_RES" ) || { echo "cannot add the installation statistics key to the server jar" >&2; rm -rf "$SR"; exit 1; }
  rm -rf "$SR"; unset KEYB64; STATS=key; echo "installation statistics: key resource added to the server jar (channel ${STATS_CHANNEL:-$CHANNEL})"
fi
echo "$STATS" > "$WORK/stats-state"
cp -r "$B/modcron-ui/dist" "$CTX/ui"
for jar in "$DATA"/plugins/*.jar; do
  id=$(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Id: //p')
  [ -n "$id" ] || { echo "$jar has no plugin descriptor" >&2; exit 1; }
  [ ! -e "$CTX/plugins/$id.jar" ] || { echo "two plugin jars with the plugin id $id: the image must hold one jar per plugin" >&2; exit 1; }
  cp "$jar" "$CTX/plugins/$id.jar"          # file name = plugin id (the entrypoint's copy rule goes by name)
done
# RELEASE_JARS="<path>=<sha256> ...": plugins bundled as the maintainer's RELEASED jar (one set of bytes per version): each file's checksum must
# match the one given (the maintainer's) and its descriptor names the plugin id. A plugin that run.sh also built from source has its jar REPLACED by the
# released one (said in the log); two release jars with one id are refused.
# The bundled plugins are listed in bundled-plugins.txt (released jars only, each checked by its sha256): unless the caller gives RELEASE_JARS itself,
# they are fetched here. BUNDLED_SKIP=<plugin ids> leaves some out (a bleeding build builds those from the development branch instead).
if [ -z "${RELEASE_JARS:-}" ] && [ -f "$HERE/bundled-plugins.txt" ]; then
  say "fetch the bundled plugins (bundled-plugins.txt)"
  RELEASE_JARS=$("$HERE/fetch-plugins.sh" "$WORK/release-jars" --tier image --skip "${BUNDLED_SKIP:-}") || { echo "fetch-plugins.sh failed" >&2; exit 1; }
  want=$(awk -v skip=",${BUNDLED_SKIP:-}," '!/^#/ && NF && $6=="image" && index(skip, "," $1 ",")==0' "$HERE/bundled-plugins.txt" | wc -l); got=$(echo "$RELEASE_JARS" | grep -c . || true)
  [ "$want" = "$got" ] || { echo "the list names $want image plugins (after BUNDLED_SKIP), $got were fetched" >&2; exit 1; }
  # the label names the commit of each release tag (the peeled tag for an annotated one), for the repositories not built here
  while read -r id repo tag sha; do
    case ",$PLUGIN_REPOS," in *",$repo,"*) continue ;; esac   # built here: its label is the built head
    refs=$(git ls-remote "https://github.com/modcron/$repo.git" "refs/tags/$tag" "refs/tags/$tag^{}")
    commit=$(printf '%s\n' "$refs" | awk '/\^\{\}$/ {print $1; exit}'); [ -n "$commit" ] || commit=$(printf '%s\n' "$refs" | awk '{print $1; exit}')
    case "$commit" in [0-9a-f]???????????????????????????????????????) ;; *) echo "cannot resolve the commit of $repo $tag" >&2; exit 1 ;; esac
    case " $PLUGIN_REVS " in *" $repo@$commit "*|*" $repo@$commit") ;; *) PLUGIN_REVS="$PLUGIN_REVS $repo@$commit" ;; esac
  done < "$WORK/release-jars/RELEASES"
fi
RJ_SEEN=" "
for rj in ${RELEASE_JARS:-}; do
  jar=${rj%%=*}; want=${rj#*=}
  [ -f "$jar" ] || { echo "RELEASE_JARS: no file $jar" >&2; exit 1; }
  [ "$(sha256sum "$jar" | cut -d' ' -f1)" = "$want" ] || { echo "RELEASE_JARS: $jar does not have the checksum $want" >&2; exit 1; }
  id=$(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Id: //p')
  [ -n "$id" ] || { echo "$jar has no plugin descriptor" >&2; exit 1; }
  case "$RJ_SEEN" in *" $id "*) echo "RELEASE_JARS: two release jars with the plugin id $id" >&2; exit 1;; esac; RJ_SEEN="$RJ_SEEN$id "
  if [ -e "$CTX/plugins/$id.jar" ]; then rm -f "$CTX/plugins/$id.jar"; echo "bundled release jar replaces the jar built from source: $id"; fi
  cp "$jar" "$CTX/plugins/$id.jar"; echo "bundled release jar: $id $(unzip -p "$jar" META-INF/MANIFEST.MF | tr -d '\r' | sed -n 's/^Modcron-Plugin-Version: //p') (sha256 ${want:0:12}...)"
done
# The manifest of the plugins in the image (/opt/modcron/plugins/plugins.json): id, file, version, sha256 of each jar, and which are the starter set
# (KEPT_PLUGINS: plugins that stay in the folder for upgrades only, not installed on a fresh server). The build fails without it.
python3 "$HERE/plugins-manifest.py" "$CTX/plugins" "${NUMBER:-$VERSION}" "${KEPT_PLUGINS-modcron-nodes-gowa}" || { echo "plugins.json could not be written" >&2; exit 1; }
[ -s "$CTX/plugins/plugins.json" ] || { echo "plugins.json is missing from the build context" >&2; exit 1; }
# Every plugin jar an edge image has shipped (so the entrypoint can tell an image's copy from a user's): the list in
# the repo plus this build's, written back to the repo for the next build.
( cat "$HERE/known-plugin-sha256.txt"; for j in "$CTX"/plugins/*.jar; do echo "$(sha256sum "$j" | cut -d' ' -f1) ${j##*/}"; done ) \
  | sort -u > "$CTX/plugins/known-image-plugins.sha256"
[ "$CHANNEL" != edge ] || cp "$CTX/plugins/known-image-plugins.sha256" "$HERE/known-plugin-sha256.txt"
cp "$HERE/Containerfile" "$HERE/entrypoint.sh" "$CTX/"
# Known issues: one source file (known-issues.txt); the image gets it as KNOWN-ISSUES.txt, with markdown bold removed.
{ echo "Known issues in this Modcron pre-release (${TAGBASE:-edge-$CORE_SHORT})"; echo; grep -v '^#' "$KNOWN_ISSUES_FILE" | grep -v '^$' | grep -v '^Known issues in this build' | sed 's/\*\*//g; s/^[ \t]\+-[ \t]*/  - /; t; s/^/- /';
  [ "$CHANNEL" != bleeding ] || echo "- This is a bleeding build from the development branch: it may be broken."; } > "$CTX/KNOWN-ISSUES.txt"
if [ -n "$NUMBER" ]; then
  # The image may not change after its tests, and the tests are where known issues come from: the image carries only the address of the page
  # for its own number (made from known-issues/<number>.txt in this repository), never the list.
  KI_URL="${KNOWN_ISSUES_BASE:-https://modcron.com/known-issues}/$NUMBER"
  echo "$KI_URL" > "$CTX/KNOWN-ISSUES-URL"
  printf 'Known issues in Modcron %s: %s\n' "$NUMBER" "$KI_URL" > "$CTX/KNOWN-ISSUES.txt"
else : > "$CTX/KNOWN-ISSUES-URL"; fi
echo "$CHANNEL" > "$CTX/CHANNEL"
# The tag this image is published under (the server shows it in its start header), and whether this core knows the launcher names
# MODCRON_IMAGE_TAG and MODCRON_IN_CONTAINER (an older server refuses unknown MODCRON_* names, so the entrypoint exports them only when "yes")
echo "${TAGBASE:-edge-$CORE_SHORT}" > "$CTX/IMAGE-TAG"
if grep -rqs --include=*.java --exclude-dir=.build --exclude-dir=test 'MODCRON_IMAGE_TAG' "$SRC" 2>/dev/null; then echo yes; else echo no; fi > "$CTX/LAUNCHER-ENV"
echo "launcher names MODCRON_IMAGE_TAG / MODCRON_IN_CONTAINER known to this core: $(cat "$CTX/LAUNCHER-ENV")"
# MODCRON_KNOWN_ISSUES_URL and MODCRON_BUILD_MANIFEST (a core with build numbers): the entrypoint exports them only when "yes"
if grep -rqs --include=*.java --exclude-dir=.build --exclude-dir=test 'MODCRON_KNOWN_ISSUES_URL' "$SRC" 2>/dev/null; then echo yes; else echo no; fi > "$CTX/LAUNCHER-ENV2"
# What this build holds, for GET /server build.components (About): the UI, the Node API and each bundled plugin, with version and commit.
python3 - "$CTX" "${NUMBER:-$VERSION}" "$UI_REV" "$NODE_API_REV" "$(grep -m1 -o '<modcron.node-api.version>[^<]*' "$SRC/pom.xml" | cut -d'>' -f2)" "$PLUGIN_REVS" "$HERE/bundled-plugins.txt" <<'PY'
import json, os, sys, zipfile
ctx, ver, ui, napi, napiver, plugs = sys.argv[1:7]
list_file = sys.argv[7] if len(sys.argv) > 7 else ""
import subprocess
# a bundled plugin's commit is the one its release tag points at (plugins that share a repository have each their own tag): looked up from the list of released jars
tag_commit = {}
if list_file and os.path.exists(list_file):
    for line in open(list_file):
        f = line.split()
        if len(f) >= 6 and not line.startswith("#"):
            try:
                out = subprocess.run(["git", "ls-remote", "https://github.com/modcron/%s.git" % f[1], "refs/tags/%s" % f[2], "refs/tags/%s^{}" % f[2]], capture_output=True, text=True, timeout=60).stdout.split()
                if out: tag_commit[f[0]] = out[-2]
            except Exception: pass
commits = dict(p.rsplit("@", 1) for p in plugs.split() if "@" in p)
comps = [{"kind": "ui", "name": "modcron-ui", "version": ver, "commit": ui},
         {"kind": "node-api", "name": "modcron-node-api", "version": napiver, "commit": napi}]
for f in sorted(os.listdir(ctx + "/plugins")):
    if not f.endswith(".jar"): continue
    m = zipfile.ZipFile(ctx + "/plugins/" + f).read("META-INF/MANIFEST.MF").decode().replace("\r", "").splitlines()
    kv = dict(l.split(": ", 1) for l in m if ": " in l)
    repo = kv.get("Modcron-Plugin-Repository", "").split("/")[-1]
    c = {"kind": "plugin", "name": kv.get("Modcron-Plugin-Id", f[:-4]), "version": kv.get("Modcron-Plugin-Version")}
    if commits.get(repo): c["commit"] = commits[repo]
    if tag_commit.get(c["name"]): c["commit"] = tag_commit[c["name"]]
    comps.append({k: v for k, v in c.items() if v})
for c in comps:
    if c.get("commit") in ("unknown", ""): c.pop("commit", None)
json.dump({"components": comps}, open(ctx + "/BUILD-MANIFEST.json", "w"), indent=1)
PY
# The bundled plugins folder: the image's plugins are loaded from /opt/modcron/plugins, not copied.
[ -z "${BUNDLED_DIR:-}" ] || { echo "BUNDLED_DIR is no longer a switch: the image always loads its plugins from /opt/modcron/plugins; unset it" >&2; exit 1; }
# The bundled plugins folder: the image's plugins load from /opt/modcron/plugins (modcron.plugins.bundled-dir), nothing is copied at start.
git -C "$SRC" grep -q 'bundledDir' -- modcron-server/src/main/java || { echo "this core has no bundled-dir setting" >&2; exit 1; }
touch "$CTX/plugins/.bundled-dir"; echo "image plugins load from /opt/modcron/plugins (modcron.plugins.bundled-dir)"
EX=${EXAMPLES:-$HERE/examples/examples.modcron-namespace.json}
cp "$EX" "$CTX/examples/"
# Every plugin the examples need must be in the image (the start bundle carries no jars).
python3 - "$EX" "$CTX/plugins" <<'PY'
import json, os, sys
d = json.load(open(sys.argv[1])); have = {f[:-4] for f in os.listdir(sys.argv[2])}
missing = sorted({n['plugin']['id'] for n in d.get('needs', {}).get('nodeTypes', []) if n.get('plugin') and n['plugin']['id'] not in have})
if missing: sys.exit('examples need plugins not in the image: ' + ', '.join(missing))
print('examples: every plugin they need is in the image')
PY
# Licences: Modcron's own (legal/LICENSE) and the third-party notices, generated here from exactly these
# artefacts (notices/notices.sh fails on any component without a known licence).
say "third-party notices"
NROOT=$WORK/notices-root; rm -rf "$NROOT" "$WORK/notices-out"; mkdir -p "$NROOT"
ln -s "$SRC" "$NROOT/modcron-core"; ln -s "$B/modcron-ui" "$NROOT/modcron-ui"
for r in ${PLUGIN_REPOS//,/ }; do ln -s "$B/$r" "$NROOT/$r"; done
MODCRON_ROOT=$NROOT NOTICES_OUT=$WORK/notices-out PLUGIN_REPOS=$PLUGIN_REPOS "$HERE/notices/notices.sh"
# Plugin jars that are in the image as RELEASED jars and whose repo was not built here: their notices come from the shipped jar itself
# (its META-INF/NOTICE and LICENSES/); the build fails if a jar has no NOTICE or an embedded library has no licence text.
SKIP_IDS=$(for r in ${PLUGIN_REPOS//,/ }; do [ "$r" = modcron-nodes ] && echo modcron-nodes-standard || echo "$r"; done | paste -sd,)
python3 "$HERE/notices/jar-notices.py" "$CTX/plugins" "$WORK/notices-out" "$SKIP_IDS" || { echo "the notices of a released plugin jar failed (see above)" >&2; exit 1; }
# every modification of a third-party component named in a shipped plugin's NOTICE is named in the top-level notices too, with where its source and diff are
python3 "$HERE/notices/modified-components.py" "$CTX/plugins" "$WORK/notices-out" || { echo "the modified third-party components could not be named (see above)" >&2; exit 1; }
cp "$HERE/legal/LICENSE" "$WORK/notices-out/THIRD-PARTY-NOTICES" "$CTX/"; cp -r "$WORK/notices-out/licenses" "$CTX/licenses"

say "check: nothing private in the context"
bad=$(find "$CTX" \( -name .git -o -name 'settings.xml' -o -name '*.key' -o -name 'first-access-key*' -o -name '.npmrc' -o -name '.env' \) -print)
[ -z "$bad" ] || { echo "private files in context: $bad" >&2; exit 1; }
# token-shaped strings in any file, jars and the UI included
if grep -rIl -E 'gh[opsu]_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{30,}' "$CTX" 2>/dev/null; then echo "token-shaped string found" >&2; exit 1; fi
for j in "$CTX"/app/modcron-server.jar "$CTX"/app/lib/*.jar "$CTX"/plugins/*.jar; do
  if unzip -p "$j" 2>/dev/null | grep -a -q -E 'gh[opsu]_[A-Za-z0-9]{36}|github_pat_[A-Za-z0-9_]{40,}'; then echo "token-shaped string in $j" >&2; exit 1; fi
done
echo "context: $(du -sh "$CTX" | cut -f1)"; ls -la "$CTX" "$CTX/plugins" "$CTX/examples"

say "build amd64 and arm64 (Docker format, so HEALTHCHECK is kept)"
for a in ${ARCHS:-amd64 arm64}; do
  $S bud --format docker --isolation chroot --network host --platform linux/$a \
    --build-arg VERSION="$VERSION" --build-arg REVISION="$CORE_FULL" \
    --build-arg UI_REVISION="$UI_REV" --build-arg NODE_API_REVISION="$NODE_API_REV" --build-arg PLUGIN_REVISIONS="$PLUGIN_REVS" \
    --build-arg BUILD_NUMBER="$NUMBER" --build-arg LICENSE_ID="$LICENSE_ID" --build-arg DOCKER_REVISION="$DOCKER_REV" --build-arg CHANNEL="$CHANNEL" \
    -t "$IMAGE:${TAGBASE:-edge-$CORE_SHORT}-$a" "$CTX"
done
TB=${TAGBASE:-edge-$CORE_SHORT}
$S manifest rm "$IMAGE:$TB" 2>/dev/null || true
$S manifest create "$IMAGE:$TB"
for a in ${ARCHS:-amd64 arm64}; do $S manifest add "$IMAGE:$TB" "containers-storage:$IMAGE:$TB-$a"; done

# The JDK class cache inside each image (CLASS_CACHE=1; see add-class-cache.sh: also its CPU build check). It rebuilds the manifest list.
if [ "${CLASS_CACHE:-1}" = 1 ]; then
  say "class cache for ${ARCHS:-amd64 arm64}"
  IMAGE="$IMAGE" ARCHS="${ARCHS:-amd64 arm64}" "$HERE/add-class-cache.sh" "$TB" || { echo "the class cache step failed" >&2; exit 1; }
fi

cat > "$WORK/build-info.txt" <<EOF
core $CORE_FULL
version $VERSION
ui $UI_REV
node-api $NODE_API_REV
plugins $PLUGIN_REVS
docker $DOCKER_REV
image $IMAGE:$TB (manifest list; -amd64, -arm64)
EOF
say "done"; cat "$WORK/build-info.txt"
