#!/bin/sh
# Runs raspi/raspi-entrypoint.sh's decision with a fake stock entrypoint and fake files. No server, no container.
set -eu
HERE=$(cd "$(dirname "$0")/.." && pwd); T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/opt" "$T/data"
printf '# hardware\nmodcron-nodes-gpio\n' > "$T/opt/PRE"
sed -e "s#^DATA=/data#DATA=$T/data#" -e "s#^PRE=.*#PRE=$T/opt/PRE#" -e "s#exec /opt/modcron/entrypoint.sh#exec $T/opt/stock.sh#" "$HERE/raspi/raspi-entrypoint.sh" > "$T/r.sh"
printf '#!/bin/sh\necho "stock sees: ${MODCRON_PLUGINS_NATIVE_ACCESS-<unset>} args=$*"\n' > "$T/opt/stock.sh"; chmod +x "$T/opt/stock.sh"
fail=0
check() { out=$(env -i PATH="$PATH" "$@" sh "$T/r.sh" $ARGS 2>&1); case "$out" in *"$EXPECT"*) echo "ok: $NAME" ;; *) echo "FAIL: $NAME: $out"; fail=1 ;; esac; }
NAME="nothing set: gpio pre-allowed"; EXPECT="stock sees: modcron-nodes-gpio"; ARGS=; check X=1
NAME="the log says which and why"; EXPECT="pre-allowed for the bundled hardware plugin(s): modcron-nodes-gpio"; check X=1
NAME="env set: left alone"; EXPECT="stock sees: other"; check MODCRON_PLUGINS_NATIVE_ACCESS=other
NAME="env set empty: left alone"; EXPECT="not added"; check MODCRON_PLUGINS_NATIVE_ACCESS=
NAME="-D option: left alone"; EXPECT="stock sees: <unset>"; check JAVA_TOOL_OPTIONS=-Dmodcron.plugins.native-access=x
NAME="argument: left alone"; EXPECT="stock sees: <unset>"; ARGS=--modcron.plugins.native-access=x; check X=1; ARGS=
printf 'modcron.plugins.native-access = mine\n' > "$T/data/modcron.properties"
NAME="settings file: left alone"; EXPECT="stock sees: <unset>"; check X=1
printf '# modcron.plugins.native-access=commented\n' > "$T/data/modcron.properties"
NAME="commented line: still pre-allowed"; EXPECT="stock sees: modcron-nodes-gpio"; check X=1
NAME="arguments passed on"; EXPECT="args=--a --b"; ARGS="--a --b"; check X=1
exit $fail
