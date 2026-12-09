#!/bin/sh
# Tests the heap logic of entrypoint.sh with fake cgroup files. No container needed: sh test-heap.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-$HOME}/heaptest.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
sed -n '/^# begin heap/,/^# end heap/p' "$here/entrypoint.sh" > "$tmp/heap.sh"
fail=0
# check <name> <v2 content|-> <v1 content|-> <MODCRON_HEAP|""> <expected HEAP|REFUSE>
check() {
  rm -f "$tmp/v2" "$tmp/v1"; [ "$2" = - ] || echo "$2" > "$tmp/v2"; [ "$3" = - ] || echo "$3" > "$tmp/v1"
  got=$( . "$tmp/heap.sh"; if choose_heap "$tmp/v2" "$tmp/v1" "$4"; then echo "$HEAP"; else echo REFUSE; fi )
  if [ "$got" = "$5" ]; then echo "ok   $1 -> $got"; else echo "FAIL $1: wanted $5, got $got"; fail=1; fi
}
check "v2 512MiB"            536870912 - ""    -Xmx128m
check "v1 512MiB"            - 536870912 ""    -Xmx128m
check "v2 1GiB"              1073741824 - ""   -Xmx574m
check "v2 max"               max - ""          -Xmx512m
check "v1 unlimited (~2^63)" - 9223372036854771712 "" -Xmx512m
check "no cgroup files"      - - ""            -Xmx512m
check "300MiB (floor)"       314572800 - ""    -Xmx128m
check "MODCRON_HEAP=128m"    536870912 - 128m  -Xmx128m
check "MODCRON_HEAP=1g"      536870912 - 1g    -Xmx1g
check "MODCRON_HEAP=64m"     536870912 - 64m   REFUSE
check "MODCRON_HEAP=127m"    536870912 - 127m  REFUSE
check "MODCRON_HEAP=lots"    536870912 - lots  REFUSE
# the collector rule
sed -n '/^# begin gc/,/^# end gc/p' "$here/entrypoint.sh" > "$tmp/gc.sh"
gcheck() {  # <name> <-Xmx flag> <MODCRON_GC|""> <expected: "serial", "g1" or REFUSE>
  got=$( . "$tmp/gc.sh"; if choose_gc "$2" "$3"; then echo "$GC"; else echo REFUSE; fi )
  if [ "$got" = "$4" ]; then echo "ok   $1 -> $got"; else echo "FAIL $1: wanted $4, got $got"; fail=1; fi
}
gcheck "heap 128m"            -Xmx128m ""       serial
gcheck "heap 255m"            -Xmx255m ""       serial
gcheck "heap 256m"            -Xmx256m ""       g1
gcheck "heap 512m"            -Xmx512m ""       g1
gcheck "heap 1g"              -Xmx1g   ""       g1
gcheck "heap 128m, MODCRON_GC=g1"      -Xmx128m g1      g1
gcheck "heap 1g, MODCRON_GC=serial"    -Xmx1g   serial  serial
gcheck "MODCRON_GC=shenandoah" -Xmx512m shenandoah REFUSE
ucheck() {  # <name> <JAVA_TOOL_OPTIONS> <JDK_JAVA_OPTIONS> <expected output or NONE>
  got=$( . "$tmp/gc.sh"; JAVA_TOOL_OPTIONS=$2 JDK_JAVA_OPTIONS=$3; if x=$(user_gc); then echo "$x"; else echo NONE; fi )
  if [ "$got" = "$4" ]; then echo "ok   $1 -> $got"; else echo "FAIL $1: wanted $4, got $got"; fail=1; fi
}
ucheck "no Java options"                 ""                          ""                      NONE
ucheck "an unrelated option"             "-Xss512k"                  ""                      NONE
ucheck "ParallelGC in JAVA_TOOL_OPTIONS" "-XX:+UseParallelGC -Xss1m" ""                      -XX:+UseParallelGC
ucheck "ZGC in JDK_JAVA_OPTIONS"         ""                          "-Dx=1 -XX:+UseZGC"     -XX:+UseZGC
exit $fail
