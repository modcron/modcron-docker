#!/bin/bash
# fake skopeo over fixtures in $FX: <tag>.raw (manifest json), <tag>.labels (json), <tag>.digest
FX=${FX:?}
fmt=""; raw=0; args=(); sub=$1; shift
for a in "$@"; do case "$a" in --raw) raw=1;; --all|--preserve-digests) ;; --format) ;; '{{.Digest}}') fmt=1;; *) args+=("$a");; esac; done
tagof() { echo "${1##*:}"; }
case $sub in
 inspect) t=$(tagof "${args[0]}"); [ -f $FX/$t.raw ] || exit 1
   if [ $raw = 1 ]; then cat $FX/$t.raw; elif [ -n "$fmt" ]; then cat $FX/$t.digest; else cat $FX/$t.labels; fi;;
 copy) s=$(tagof "${args[0]}"); d=$(tagof "${args[1]}"); for e in raw labels digest; do cp $FX/$s.$e $FX/$d.$e; done; echo "copied $s -> $d" >&2;;
esac
