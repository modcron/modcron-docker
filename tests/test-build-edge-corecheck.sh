#!/bin/bash
# build-edge.sh: a core named with its full 40 characters must be the commit that was checked out, else nothing is compiled; a short name is not compared.
# The test runs the one line of build-edge.sh itself with made-up variables (no build, no network).
cd "$(dirname "$0")/.." || exit 1; fails=0
L=$(grep -F 'a full commit named is the commit built' build-edge.sh); [ -n "$L" ] || { echo "FAIL: the line was not found"; exit 1; }
t() { # name CORE CORE_FULL want-rc
  out=$( ( CORE=$2; CORE_FULL=$3; eval "$L"; echo REACHED ) 2>&1 ); rc=$?
  if [ "$4" = 0 ]; then [[ "$out" == *REACHED* ]] && [ $rc = 0 ] && echo "ok   $1" || { echo "FAIL $1: $out"; fails=$((fails+1)); }
  else [ $rc = 1 ] && [[ "$out" != *REACHED* ]] && [[ "$out" == *"nothing is compiled"* ]] && echo "ok   $1" || { echo "FAIL $1: rc=$rc $out"; fails=$((fails+1)); }; fi
}
A=0123456789abcdef0123456789abcdef01234567; B=fedcba9876543210fedcba9876543210fedcba98
t "40 characters, same commit"            $A $A 0
t "40 characters, another commit: stop"   $A $B 1
t "short name (7), not compared"          ${A:0:7} $B 0
t "a branch name, not compared"           next $B 0
[ $fails = 0 ] && echo PASS || { echo "$fails FAILED"; exit 1; }
