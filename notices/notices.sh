#!/usr/bin/env bash
# Writes THIRD-PARTY-NOTICES and licenses/ for the Modcron Docker image, from the real dependency lists and the
# shipped jars. Exit code is not 0 if any shipped component has no known licence (or code in a jar cannot be accounted for).
#
#   MODCRON_ROOT=<dir with the built checkouts modcron-core, modcron-ui and each repo in PLUGIN_REPOS>
#   PLUGIN_REPOS=<comma-separated plugin repos in the image, e.g. modcron-nodes,modcron-nodes-google,...>
#   NOTICES_OUT=<output dir>   (default: ./out next to this script)
#   SERVER_JAR=<server jar>    (default: MODCRON_ROOT/modcron-core/modcron-server/target/modcron-server-*.jar)
#
# The checkouts must be built already (core: mvn install; plugins: mvn package; ui: npm ci + build).
# Needs python3, mvn (reads ~/.m2; runs only 'dependency:list', no repo is changed), npm/npx (license-checker-rseidelsohn).
# Vendored licence texts and upstream files (UPL, ICU, zstd, graaljs notices): data/ (see data/README.md).
set -euo pipefail
export PLUGIN_REPOS="${PLUGIN_REPOS:?PLUGIN_REPOS=<comma-separated plugin repos>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
export MODCRON_ROOT="${MODCRON_ROOT:-$HOME/work}"
export NOTICES_OUT="${NOTICES_OUT:-$HERE/out}"
if [ -z "${SERVER_JAR:-}" ]; then
  shopt -s nullglob
  jars=("$MODCRON_ROOT"/modcron-core/modcron-server/target/modcron-server-*.jar)
  [ ${#jars[@]} -eq 1 ] || { echo "Expected exactly one server jar, found ${#jars[@]} (set SERVER_JAR)" >&2; exit 2; }
  SERVER_JAR="${jars[0]}"
fi
export SERVER_JAR
for r in modcron-core ${PLUGIN_REPOS//,/ } modcron-ui; do
  [ -d "$MODCRON_ROOT/$r" ] || { echo "Missing checkout $MODCRON_ROOT/$r" >&2; exit 2; }
done
{ echo "Source commits:"; for r in modcron-core ${PLUGIN_REPOS//,/ } modcron-ui; do
    echo "  $r $(git -C "$MODCRON_ROOT/$r" rev-parse HEAD 2>/dev/null || echo unknown)"; done; } > "$HERE/.commits.txt"
rc=0; python3 "$HERE/notices.py" || rc=$?
mkdir -p "$NOTICES_OUT"; cp "$HERE/.commits.txt" "$NOTICES_OUT/SOURCE-COMMITS.txt"; rm -f "$HERE/.commits.txt"
exit $rc
