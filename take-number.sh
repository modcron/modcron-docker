#!/bin/bash
# Takes the next build number and prints it (only that, on stdout). One call per published build: bleeding.sh and the cut's build.
#   take-number.sh <core-commit> ["a note: the pins, who"]        e.g. 0.3.200
# A number is taken by CREATING the ref refs/numbers/<line>.<n> in modcron-core through the GitHub API (POST git/refs): a tag object
# naming the core commit and the note, and a ref pointing at it. The API answers 422 "Reference already exists" to a second create,
# so two callers, on any machine, can never hold one number; a rebuilt build host loses nothing; a number is never used again, also
# when the build fails (it stays a gap). (A plain `git push` of a ref that exists is NOT refused by GitHub: it overwrites.)
# Test it against a scratch place: NUMBERS_NS=refs/numbers-test-<x> (refs deleted afterwards). NUMBERS_REMOTE=<path of a bare repo> uses
# plain git instead, for the offline tests only (not atomic across machines).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
CORE=${1:?usage: take-number.sh <core-commit> [note]}
NOTE=${2:-}
REMOTE=${NUMBERS_REMOTE:-https://github.com/modcron/modcron-core.git}
API_REPO=${NUMBERS_API_REPO:-modcron/modcron-core}   # used when NUMBERS_REMOTE is not set
NS=${NUMBERS_NS:-refs/numbers}
CACHE=${NUMBERS_CACHE:-$HOME/build/numbers.git}
line=$(sed -n 's/^line=//p' "$HERE/version-line"); first=$(sed -n 's/^first=//p' "$HERE/version-line")
[[ "$line" =~ ^[0-9]+\.[0-9]+$ && "$first" =~ ^[0-9]+$ ]] || { echo "take-number: version-line is not line=<a.b> and first=<n>" >&2; exit 1; }
# The daily numbers: from daily-from on, a number is YY.M.DDNN of the UTC date: the day's first build DD00 (the cut's, taken with
# NUMBERS_FIRST_OF_DAY=1), later ones DD01, DD02, ... (at most DD99); on the 1st of a month the first is .0, then 101, 102, ... Before daily-from the old
# counter above. A caller that is not the day's first (bleeding) gets exit 75 and no number while the day's first is not taken yet and it is before
# 09:00 UTC (the cut's pin is at 07:00); after 09:00 it takes DD01 anyway, so a late pin never blocks bleeding for a day.
# NUMBERS_NOW=<UTC iso time> and NUMBERS_DAILY_FROM=<UTC iso time> are for the tests.
DAILY_FROM=${NUMBERS_DAILY_FROM-$(sed -n 's/^daily-from=//p' "$HERE/version-line")}
NOW_ISO=${NUMBERS_NOW:-$(date -u +%Y-%m-%dT%H:%M:%SZ)}
DAILY=0; [ -n "$DAILY_FROM" ] && [[ ! "$NOW_ISO" < "$DAILY_FROM" ]] && DAILY=1
if [ "$DAILY" = 1 ]; then
  [[ "$NOW_ISO" =~ ^([0-9]{4})-([0-9]{2})-([0-9]{2})T([0-9]{2}): ]] || { echo "take-number: cannot read the time '$NOW_ISO'" >&2; exit 1; }
  YY=$(( 10#${BASH_REMATCH[1]} % 100 )); MM=$(( 10#${BASH_REMATCH[2]} )); DD=$(( 10#${BASH_REMATCH[3]} )); HH=$(( 10#${BASH_REMATCH[4]} ))
  line=$YY.$MM; DBASE=$(( DD * 100 )); DFIRST=$DBASE; [ "$DD" = 1 ] && DFIRST=0
fi
mkdir -p "$(dirname "$CACHE")"; exec 9>"$CACHE.lock"; flock 9   # callers on this machine one at a time (other machines: the remote refuses a second push)
[ -d "$CACHE" ] || { mkdir -p "$CACHE"; git init -q --bare "$CACHE"; }
G="git -C $CACHE"
$G fetch -q "$REMOTE" "$CORE" 2>/dev/null || $G fetch -q "$REMOTE" "+refs/heads/*:refs/remotes/o/*" || { echo "take-number: cannot fetch $CORE from $REMOTE" >&2; exit 1; }
FULL=$($G rev-parse --verify -q "$CORE^{commit}") || { echo "take-number: $CORE is not a commit of $REMOTE" >&2; exit 1; }
ME=${NUMBERS_BY:-$(id -un)}
# NUMBERS_EXACT=<a.b.c>: take exactly that number by hand (e.g. the monthly 26.12.0, built from the same pins as a day's first build); it fails when it is taken.
EXACT=${NUMBERS_EXACT:-}
[ -z "$EXACT" ] || [[ "$EXACT" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "take-number: NUMBERS_EXACT '$EXACT' is not a build number like 26.12.0" >&2; exit 1; }
for try in 1 2 3 4 5 6 7 8; do
  if [ -n "$EXACT" ]; then
    line=${EXACT%.*}; n=${EXACT##*.}
    [ -z "$(git ls-remote "$REMOTE" "$NS/$EXACT")" ] || { echo "take-number: $EXACT is taken already" >&2; exit 1; }
  elif [ "$DAILY" = 1 ]; then
    todays=$(git ls-remote "$REMOTE" "$NS/$line.*" | sed -n "s#.*$NS/$line\.\([0-9][0-9]*\)\$#\1#p" | awk -v b=$DBASE -v f=$DFIRST '$1==f || ($1>b && $1<=b+99)' | sort -n)
    if [ "${NUMBERS_FIRST_OF_DAY:-0}" = 1 ]; then
      grep -qx "$DFIRST" <<<"$todays" && { echo "take-number: the day's first number $line.$DFIRST is taken already" >&2; exit 1; }
      n=$DFIRST
    else
      if ! grep -qx "$DFIRST" <<<"$todays" && [ "$HH" -lt 9 ]; then echo "take-number: the day's first build ($line.$DFIRST) is not taken yet: wait (until 09:00 UTC)" >&2; exit 75; fi
      last=$(tail -1 <<<"$todays"); n=$(( ${last:-$DBASE} + 1 )); [ "$n" -gt "$DBASE" ] || n=$(( DBASE + 1 ))
      [ "$n" -le $(( DBASE + 99 )) ] || { echo "take-number: more than 99 builds today" >&2; exit 1; }
    fi
  else
  last=$(git ls-remote "$REMOTE" "$NS/$line.*" | sed -n "s#.*$NS/$line\.\([0-9][0-9]*\)\$#\1#p" | sort -n | tail -1)
  n=$(( ${last:-$((first-1))} + 1 )); [ "$n" -ge "$first" ] || n=$first
  fi
  num=$line.$n
  tag=numbers-$num-$$
  MSG="build number $num taken by $ME at $(date -u +%Y-%m-%dT%H:%M:%SZ) for core $FULL${NOTE:+
$NOTE}"
  if [ -z "${NUMBERS_REMOTE:-}" ]; then
    # the API: a tag object (kept, with the pins), then the ref; a 422 means someone has this number
    TSHA=$(gh api -X POST "repos/$API_REPO/git/tags" -f tag="numbers-$num" -f message="$MSG" -f object="$FULL" -f type=commit \
             -f "tagger[name]=Modcron" -f "tagger[email]=noreply@modcron.com" -f "tagger[date]=$(date -u +%Y-%m-%dT%H:%M:%SZ)" --jq .sha) \
      || { echo "take-number: cannot create the tag object in $API_REPO (is gh signed in with write access?)" >&2; exit 1; }
    OUT=$(gh api -X POST "repos/$API_REPO/git/refs" -f ref="$NS/$num" -f sha="$TSHA" 2>&1) && { echo "$num"; exit 0; }
    case "$OUT" in *"already exists"*|*422*) ;; *) echo "take-number: the API refused: $OUT" >&2; exit 1;; esac
  else
  GIT_COMMITTER_NAME=${GIT_COMMITTER_NAME:-Modcron} GIT_COMMITTER_EMAIL=${GIT_COMMITTER_EMAIL:-noreply@modcron.com} \
    $G tag -a -f -m "$MSG" "$tag" "$FULL"
  if $G push -q "$REMOTE" "refs/tags/$tag:$NS/$num" 2>/dev/null; then
    $G tag -d "$tag" >/dev/null; echo "$num"; exit 0
  fi
  fi
  $G tag -d "$tag" >/dev/null 2>&1 || true
  [ -z "$EXACT" ] || { echo "take-number: $num is taken already" >&2; exit 1; }
  echo "take-number: $num was taken meanwhile, trying again" >&2; sleep 1
done
echo "take-number: no number could be taken after 8 tries (is the remote $REMOTE writable?)" >&2; exit 1
