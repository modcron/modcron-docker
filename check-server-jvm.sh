#!/bin/bash
# The collector rule is written twice: here (entrypoint.sh) and in com.modcron.testing.ServerJvm (modcron-node-testing), which tests start servers with.
# This compares them: for several heaps (and MODCRON_GC values) the options the entrypoint gives the server and those ServerJvm prints must be the same SET.
#   ./check-server-jvm.sh <modcron-node-testing jar>      exit 0 = same; exit 3 = the jar has no ServerJvm (skipped, said in words); else 1
set -u
here=$(cd "$(dirname "$0")" && pwd); jar=${1:?node-testing jar}
unzip -l "$jar" 2>/dev/null | grep -q 'com/modcron/testing/ServerJvm.class' || { echo "check-server-jvm: this node-testing jar has no ServerJvm (not on this core yet): skipped"; exit 3; }
tmp=$(mktemp -d "${TMPDIR:-$HOME}/sjvm.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
sed -n '/^# begin gc/,/^# end gc/p' "$here/entrypoint.sh" > "$tmp/gc.sh"
FIXED=$(grep -m1 '^java "\$HEAP"' "$here/entrypoint.sh" | grep -o -e '-XX:+ExitOnOutOfMemoryError' -e '-XX:TrimNativeHeapInterval=[0-9]*' | tr '\n' ' ')
fail=0
case_() {  # <-Xmx> <MODCRON_GC or empty> 
  local x=$1 g=$2 mine theirs rc
  mine=$( . "$tmp/gc.sh"; if choose_gc "$x" "$g"; then gc_args; echo "$GC_ARGS $FIXED" | tr ' ' '\n' | grep . | sort | tr '\n' ' '; else echo REFUSED; fi )
  theirs=$(MODCRON_GC="$g" java -cp "$jar" com.modcron.testing.ServerJvm "$x" 2>/dev/null); rc=$?
  if [ $rc -ne 0 ]; then theirs=REFUSED; else theirs=$(echo "$theirs" | tr ' ' '\n' | grep . | sort | tr '\n' ' '); fi
  if [ "$mine" = "$theirs" ]; then echo "ok   $x GC='$g': $mine"; else echo "FAIL $x GC='$g': entrypoint [$mine] ServerJvm [$theirs]"; fail=1; fi
}
for x in -Xmx128m -Xmx255m -Xmx256m -Xmx512m -Xmx2g; do case_ $x ""; done
case_ -Xmx512m serial; case_ -Xmx128m g1; case_ -Xmx512m G1; case_ -Xmx512m " serial"; case_ -Xmx512m zgc
exit $fail
