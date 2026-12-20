#!/bin/sh
# Tests the heap logic of entrypoint.sh with fake cgroup files. No container needed: sh test-heap.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
tmp=$(mktemp -d "${TMPDIR:-$HOME}/heaptest.XXXXXX"); trap 'rm -rf "$tmp"' EXIT
sed -n '/^# begin heap/,/^# end heap/p' "$here/entrypoint.sh" > "$tmp/heap.sh"
fail=0
# check <name> <v2 content|-> <v1 content|-> <MODCRON_HEAP|""> <expected HEAP|REFUSE>
check() {   # the optional 6th argument is the machine's MemTotal in kB (without it there is no meminfo file)
  rm -f "$tmp/v2" "$tmp/v1" "$tmp/mi"; [ "$2" = - ] || echo "$2" > "$tmp/v2"; [ "$3" = - ] || echo "$3" > "$tmp/v1"
  [ -z "${6:-}" ] || printf 'MemTotal:       %s kB\nMemFree:        1 kB\n' "$6" > "$tmp/mi"
  got=$( . "$tmp/heap.sh"; if choose_heap "$tmp/v2" "$tmp/v1" "$4" "$tmp/mi"; then echo "$HEAP"; else echo REFUSE; fi )
  if [ "$got" = "$5" ]; then echo "ok   $1 -> $got"; else echo "FAIL $1: wanted $5, got $got"; fail=1; fi
}
check "v2 512MiB"            536870912 - ""    -Xmx128m
check "v1 512MiB"            - 536870912 ""    -Xmx128m
check "v2 1GiB"              1073741824 - ""   -Xmx574m
check "v2 max"               max - ""          -Xmx512m
check "v1 unlimited (~2^63)" - 9223372036854771712 "" -Xmx512m
check "no cgroup files"      - - ""            -Xmx512m
check "300MiB (floor)"       314572800 - ""    -Xmx128m
# no container limit: the machine's memory counts too (a Pi Zero 2 W has 462 MB; defect filed 14 Dec, pi-tester)
check "no limit, 462 MB machine"     - - ""    -Xmx128m 473088
check "no limit, 1 GB machine"       - - ""    -Xmx512m 1048576
check "no limit, 800 MB machine"     - - ""    -Xmx350m 819200
check "no limit, 2 GB machine"       max - ""  -Xmx512m 2097152
check "no limit, 94 GB machine"      - - ""    -Xmx512m 98566144
check "no limit, junk meminfo"       - - ""    -Xmx512m 12x
check "limit 1 GiB beats a small meminfo" 1073741824 - "" -Xmx574m 473088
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
# shared threads for nodes on one or two CPUs
sed -n '/^# begin cpus/,/^# end cpus/p' "$here/entrypoint.sh" > "$tmp/cpus.sh"
ccheck() {  # <name> <v2 cpu.max|-> <v1 quota|-> <v1 period|-> <CPUs it may run on> <the user's Java options> <expected CPUs counted, or "" when unknown>
  rm -f "$tmp/cm" "$tmp/cq" "$tmp/cp"; [ "$2" = - ] || echo "$2" > "$tmp/cm"; [ "$3" = - ] || echo "$3" > "$tmp/cq"; [ "$4" = - ] || echo "$4" > "$tmp/cp"
  got=$( set -eu; . "$tmp/cpus.sh"; n=$(jvm_cpus "$tmp/cm" "$tmp/cq" "$tmp/cp" "$5"); choose_parallelism "$n" $6; echo "$n|${PAR_ARG:-none}" )
  if [ "$got" = "$7" ]; then echo "ok   $1 -> $got"; else echo "FAIL $1: wanted $7, got $got"; fail=1; fi
}
P4=-Djdk.virtualThreadScheduler.parallelism=4
ccheck "v2 --cpus=1"                  "100000 100000" - - 32 ""  "1|$P4"
ccheck "v2 --cpus=2"                  "200000 100000" - - 32 ""  "2|$P4"
ccheck "v2 --cpus=1.5 (rounded up)"   "150000 100000" - - 32 ""  "2|$P4"
ccheck "v2 --cpus=2.5 (rounded up)"   "250000 100000" - - 32 ""  "3|none"
ccheck "v2 --cpus=4"                  "400000 100000" - - 32 ""  "4|none"
ccheck "v2 --cpus=0.5"                "50000 100000"  - - 32 ""  "1|$P4"
ccheck "v2 no limit, 32 CPUs"         "max 100000"    - - 32 ""  "32|none"
ccheck "v2 no limit, --cpuset-cpus=0,1" "max 100000"  - - 2  ""  "2|$P4"
ccheck "v2 --cpus=4 on 1 CPU"         "400000 100000" - - 1  ""  "1|$P4"
ccheck "v1 --cpus=2"                  - 200000 100000   32 ""  "2|$P4"
ccheck "v1 --cpus=1"                  - 100000 100000   32 ""  "1|$P4"
ccheck "v1 --cpus=4"                  - 400000 100000   32 ""  "4|none"
ccheck "v1 no limit (-1)"             - -1 100000       32 ""  "32|none"
ccheck "v1 no limit, 2 CPUs"          - -1 100000       2  ""  "2|$P4"
ccheck "no cgroup files, 2 CPUs"      - - -             2  ""  "2|$P4"
ccheck "no cgroup files, 8 CPUs"      - - -             8  ""  "8|none"
ccheck "CPUs not known"               - - -             "" ""  "|none"
ccheck "junk cpu.max"                 "x y"           - - 2  ""  "2|$P4"
ccheck "empty cpu.max"                ""              - - 32 ""  "32|none"
ccheck "user's parallelism=2 on 1 CPU" "100000 100000" - - 32 "-Xss1m -Djdk.virtualThreadScheduler.parallelism=2" "1|none"
ccheck "user's parallelism=16 on 2 CPUs" "200000 100000" - - 32 "-Djdk.virtualThreadScheduler.parallelism=16" "2|none"
ccheck "user's ActiveProcessorCount=8 on 2 CPUs" "200000 100000" - - 32 "-XX:ActiveProcessorCount=8" "2|none"
ccheck "user's ActiveProcessorCount=2 on 32 CPUs" "max 100000" - - 32 "-XX:ActiveProcessorCount=2" "32|$P4"
ccheck "user's ActiveProcessorCount=-1 (unset)"   "max 100000" - - 32 "-XX:ActiveProcessorCount=-1" "32|none"
exit $fail
