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
exit $fail
