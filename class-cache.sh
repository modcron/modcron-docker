#!/bin/bash
# The class cache of the server (called by entrypoint.sh; needs bash). Environment in: HEAP, NATIVE_ARG, BUNDLED_ARG, APP, JAR.
# Prints the cache file to use (or nothing) on stdout; every message goes to stderr (the container log), so that it is shown at once.
# The JDK's cache of the server's classes makes later starts faster. It is made on the first start of this container, by a short run of
# the server of its own BEFORE the real server starts (never two servers at once), and kept in the container's own writable layer
# (/opt/modcron/cache; else /tmp): it survives a restart and a reboot, goes away with the container (an image update is a new container),
# and never lands in /data. A killed making leaves nothing usable and the next start tries again; a cache that does not fit this JVM
# and these options is ignored, in one plain line. Off unless MODCRON_CLASS_CACHE=true.
say() { echo "modcron: class cache: $*" >&2; }
cache_ok() { java "$HEAP" ${NATIVE_ARG:+"$NATIVE_ARG"} -XX:AOTCache="$1" -XX:AOTMode=on -Xlog:disable -cp "$JAR" -version >/dev/null 2>&1; }
make_cache() {   # make_cache <cache file>: one run of the server on a loopback port of its own, stopped by us, then an atomic rename
  local out=$1 tmp=$1.tmp td port tries=0 pid up=0 i
  rm -f "$tmp"; td=$(mktemp -d /tmp/modcron-class-cache.XXXXXX 2>/dev/null) || return 1
  while :; do
    port=$((30000 + RANDOM % 20000)); tries=$((tries+1))
    ( exec 3<>/dev/tcp/127.0.0.1/$port ) 2>/dev/null || ( exec 3<>/dev/tcp/127.0.0.1/$((port+1)) ) 2>/dev/null || break
    [ $tries -gt 20 ] && { rm -rf "$td"; return 1; }
  done
  MODCRON_PLUGINS_DOWNLOADS=false java "$HEAP" ${NATIVE_ARG:+"$NATIVE_ARG"} -Dpolyglot.engine.userResourceCache=/tmp/.polyglot-cache -XX:+ExitOnOutOfMemoryError \
    -XX:AOTCacheOutput="$tmp" -Xlog:disable -jar "$JAR" --modcron.data-dir="$td" --modcron.ui-dir="$APP/ui" ${BUNDLED_ARG:+"$BUNDLED_ARG"} \
    --modcron.bundle="$APP/examples/examples.modcron-namespace.json" --server.port=$port --modcron.flow-listener-port=$((port+1)) > "$td/log" 2>&1 &
  pid=$!
  trap 'kill -TERM $pid 2>/dev/null; sleep 1; kill -KILL $pid 2>/dev/null; rm -rf "$tmp" "$td"; exit 143' TERM INT
  for i in $(seq 1 240); do kill -0 $pid 2>/dev/null || break; grep -q 'Started ModcronServerApplication' "$td/log" 2>/dev/null && { up=1; break; }; sleep 0.5; done
  if [ $up = 1 ]; then sleep 2; kill -TERM $pid 2>/dev/null; for i in $(seq 1 240); do kill -0 $pid 2>/dev/null || break; sleep 0.5; done; fi
  kill -0 $pid 2>/dev/null && { kill -KILL $pid 2>/dev/null; up=0; }
  wait $pid 2>/dev/null; trap - TERM INT
  rm -rf "$td"
  if [ $up = 1 ] && [ -s "$tmp" ] && cache_ok "$tmp"; then mv -f "$tmp" "$out"; return 0; fi
  rm -f "$tmp"; return 1
}
# A cache made when the image was built (/opt/modcron/app/app.aot): used whenever the JVM accepts it; never made here.
IMG_FILE=$APP/app/app.aot
if [ -f "$IMG_FILE" ]; then
  if cache_ok "$IMG_FILE"; then say "in use"; echo "$IMG_FILE"
  else
    say "not used (it doesn't match this image or these settings)"
    # MODCRON_CLASS_CACHE_VERBOSE=true: say what the JVM said (for a report; the entrypoint passes the JVM's own [aot] lines on in that case)
    [ "${MODCRON_CLASS_CACHE_VERBOSE:-false}" = true ] && java "$HEAP" ${NATIVE_ARG:+"$NATIVE_ARG"} -XX:AOTCache="$IMG_FILE" -XX:AOTMode=on -Xlog:aot*=info,cds*=info:stderr -cp "$JAR" -version 2>&1 >/dev/null | sed 's/^/modcron: class cache (JVM): /' >&2
  fi
  exit 0
fi
[ "${MODCRON_CLASS_CACHE:-false}" = true ] || exit 0   # off by default: a host without a memory limit is not a host with memory to spare
DIR=
for d in "$APP/cache" /tmp/modcron-class-cache; do mkdir -p "$d" 2>/dev/null && [ -w "$d" ] && { DIR=$d; break; }; done
[ -n "$DIR" ] || exit 0
FILE=$DIR/app.aot; rm -f "$FILE.tmp"
if [ -f "$FILE" ]; then
  if cache_ok "$FILE"; then say "in use"; echo "$FILE"
  else say "not used (it doesn't match this image or these settings)"; fi
else
  # Making needs about 1.1 GB of memory at its peak (the JDK writes the cache from a second JVM while the first is still there). A container
  # with a smaller memory limit is not asked to: it starts normally and says why. No limit found: go ahead.
  LIM=; for f in ${MODCRON_CLASS_CACHE_LIMIT_FILE:-} /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes; do   # (the first one is for the smoke test)
  [ -n "$f" ] || continue; [ -r "$f" ] && { LIM=$(cat "$f" 2>/dev/null); break; }; done
  case "$LIM" in ''|*[!0-9]*) LIM= ;; esac
  if [ -n "$LIM" ] && [ "$LIM" -lt 1099511627776 ] && [ "$LIM" -lt $(( ${MODCRON_CLASS_CACHE_MIN_MB:-1536} * 1048576 )) ]; then
    say "not made (this container has too little memory to make it)"; exit 0
  fi
  say "being made on this start (later starts are faster)"
  if make_cache "$FILE"; then say "in use"; echo "$FILE"
  else say "could not be made (starting without it)"; fi
fi
