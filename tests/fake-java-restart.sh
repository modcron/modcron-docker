#!/bin/sh
# stand-in java: -version checks succeed; the "server": run 1 exits 75 after 3 s, run 2 stays up until TERM (143), later runs exit 75 at once
for a in "$@"; do [ "$a" = -version ] && exit 0; done
n=$(cat /data/runs 2>/dev/null || echo 0); n=$((n+1)); echo $n > /data/runs; echo "fake-server run $n args: $(echo "$*" | cut -c1-60)"
case $n in
  1) sleep 3; echo "fake: asking for restart"; exit 75 ;;
  2) trap 'echo "fake: soft stop"; exit 143' TERM; while :; do sleep 1; done ;;
  *) exit 75 ;;
esac
