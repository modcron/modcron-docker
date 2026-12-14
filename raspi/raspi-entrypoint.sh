#!/bin/sh
# Entrypoint of the Raspberry Pi image. POSIX sh. Allows native code for the bundled hardware plugins listed in
# /opt/modcron/NATIVE-ACCESS-PREALLOWED, but only when the operator has set modcron.plugins.native-access nowhere; then it hands over to
# the stock entrypoint unchanged. (A baked-in ENV would win over the settings file, so the setting is exported here instead.)
set -eu
DATA=/data
PRE=/opt/modcron/NATIVE-ACCESS-PREALLOWED
# begin native (test-raspi-entrypoint.sh extracts this block)
# Read as the server does: the environment, then a -D option, then the settings file in the data folder (the stock entrypoint's own order).
operator_native_access() {
  if [ -n "${MODCRON_PLUGINS_NATIVE_ACCESS+x}" ]; then return 0; fi
  for a in ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-} "$@"; do
    case "$a" in -Dmodcron.plugins.native-access=*|--modcron.plugins.native-access=*) return 0 ;; esac
  done
  if [ -r "$DATA/modcron.properties" ] && awk -F= '/^[ \t]*[#!]/ {next} { k=$1; gsub(/[ \t]/,"",k); if (k=="modcron.plugins.native-access") f=1 } END { exit f ? 0 : 1 }' "$DATA/modcron.properties"; then return 0; fi
  return 1
}
# end native
if [ -r "$PRE" ]; then
  IDS=$(grep -v '^#' "$PRE" | tr -d ' \t\r' | grep -v '^$' | tr '\n' ',' | sed 's/,$//' || true)
  if [ -z "$IDS" ]; then :
  elif operator_native_access "$@"; then
    echo "modcron: Raspberry Pi image: native access is set by you (modcron.plugins.native-access); the pre-allowed hardware plugins ($IDS) are not added"
  else
    export MODCRON_PLUGINS_NATIVE_ACCESS="$IDS"
    echo "modcron: Raspberry Pi image: native access pre-allowed for the bundled hardware plugin(s): $IDS (they talk to the Pi's own hardware; set modcron.plugins.native-access to choose your own list)"
  fi
fi
exec /opt/modcron/entrypoint.sh "$@"
