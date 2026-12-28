#!/bin/sh
# Modcron container entrypoint. POSIX sh, no tools beyond the base image's.
# Runs the server as its child and forwards SIGTERM/SIGINT to it, so that `docker stop` is a soft stop; the server exits 75 to ask for a restart
# (Settings: Restart), and then this script runs again from the top, reading the environment and /data/modcron.properties anew.
set -eu

DATA=/data
APP=/opt/modcron

die() { echo "modcron: $*" >&2; exit 1; }

# Where the licences are, first, at every start (the server prints the notice and the terms in full itself, once; also /opt/modcron/LICENSE).
echo "modcron: Licences: Modcron's own /opt/modcron/LICENSE, third-party /opt/modcron/THIRD-PARTY-NOTICES (the server prints the notice and the terms itself)"
if [ "$(cat "$APP/CHANNEL" 2>/dev/null)" = bleeding ]; then
  echo "modcron: This is a bleeding build from the development branch: it may be broken."
fi
if [ -r "$APP/KNOWN-ISSUES-URL" ]; then
  # a numbered build: its known issues are on a page, the image carries only the address
  echo "modcron: known issues of this version: $(head -1 "$APP/KNOWN-ISSUES-URL")"
elif [ -r "$APP/KNOWN-ISSUES.txt" ]; then
  n=$(grep -c '^- ' "$APP/KNOWN-ISSUES.txt" || true)
  echo "modcron: $n known issue(s) in this build: docker exec <container> cat /opt/modcron/KNOWN-ISSUES.txt"
fi

# The data directory must be a writable directory for this user: say so plainly before the server tries to lock it.
FIX="Use a named volume (-v modcron-data:$DATA), or give the host folder to this user (chown -R $(id -u):$(id -g) <folder>), or run the container as the folder's owner (--user <uid>:<gid>)."
owner_mode() { stat -c 'owner %u:%g, mode %a' "$1" 2>/dev/null || echo "owner and mode unknown"; }
check_data_writable() {
  [ -e "$DATA" ] || die "$DATA does not exist. $FIX Not starting."
  [ -d "$DATA" ] || die "$DATA is not a directory ($(owner_mode "$DATA")). $FIX Not starting."
  probe="$DATA/.modcron-write-check.$$"
  if ! ( : > "$probe" ) 2>/dev/null; then
    die "$DATA is not writable by user $(id -u):$(id -g) ($(owner_mode "$DATA"); read-only if mounted :ro). $FIX Not starting."
  fi
  rm -f "$probe"
  for f in "$DATA/modcron.lock" "$DATA/secrets.key" "$DATA/configuration"; do
    if [ -e "$f" ] && [ ! -w "$f" ]; then
      die "$f is not writable by user $(id -u):$(id -g) ($(owner_mode "$f"): the data was made by another user). $FIX Not starting."
    fi
  done
}
check_data_writable

# ---- heap ------------------------------------------------------------------
# begin heap (test-heap.sh extracts this block and feeds it fake cgroup files)
MIN_HEAP_MB=128
RESERVE_MB=450          # left for everything that is not heap (metaspace, threads, the OS's page cache)
NO_LIMIT_HEAP=512m
HUGE=1099511627776      # a limit above 1 TiB is "no limit" (cgroup v1 reports ~2^63 when unlimited)

# memory_limit <cgroup v2 file> <cgroup v1 file>: the container's memory limit in bytes, or nothing if there is none.
memory_limit() {
  for f in "$1" "$2"; do
    if [ -r "$f" ]; then
      v=$(cat "$f" 2>/dev/null) || continue
      case "$v" in ''|*[!0-9]*) continue ;; esac     # "max" or junk: no limit here
      [ "${#v}" -le 18 ] || continue                  # does not fit a shell integer: no limit
      [ "$v" -lt "$HUGE" ] || continue
      echo "$v"; return 0
    fi
  done
  return 0
}

# choose_heap <v2 file> <v1 file> <MODCRON_HEAP value or empty> [<meminfo file>]: sets HEAP (the -Xmx flag) and WHY, or returns 1 with
# the reason in WHY when the start must be refused.
# A size in the words the server's start line uses: "N MB" below 1 GB; from 1 GB "N.N GB" (1024-based, one decimal below 10 GB), whole GB from 10 GB.
size_words() {
  mb=$1
  if [ "$mb" -lt 1024 ]; then echo "$mb MB"
  elif [ "$mb" -lt 10240 ]; then t=$(( (mb * 10 + 512) / 1024 )); echo "$((t / 10)).$((t % 10)) GB"
  else echo "$(( (mb + 512) / 1024 )) GB"; fi
}
choose_heap() {
  if [ -n "$3" ]; then
    case "$3" in
      [1-9]*[mMgG]) ;;
      *) WHY="MODCRON_HEAP='$3' is not a size such as 256m or 1g."; return 1 ;;
    esac
    num=${3%?}
    case "$num" in *[!0-9]*) WHY="MODCRON_HEAP='$3' is not a size such as 256m or 1g."; return 1 ;; esac
    case "$3" in *[gG]) mb=$((num * 1024)) ;; *) mb=$num ;; esac
    if [ "$mb" -lt "$MIN_HEAP_MB" ]; then
      WHY="MODCRON_HEAP=$3 is below the smallest heap this image starts with (${MIN_HEAP_MB}m). Not starting."
      return 1
    fi
    HEAP="-Xmx$3"; WHY="MODCRON_HEAP=$3"
    return 0
  fi
  limit=$(memory_limit "$1" "$2")
  if [ -n "$limit" ]; then
    limit_mb=$((limit / 1048576))
    mb=$((limit_mb - RESERVE_MB))
    if [ "$mb" -lt "$MIN_HEAP_MB" ]; then
      mb=$MIN_HEAP_MB
      WHY="container memory limit $(size_words "$limit_mb") minus $(size_words "$RESERVE_MB") is below the minimum, so the minimum ${MIN_HEAP_MB}m"
      # The server itself now says, at start and in Settings > About, when a container is too small for its heap.
    else
      WHY="container memory limit $(size_words "$limit_mb") minus $(size_words "$RESERVE_MB")"
    fi
    HEAP="-Xmx${mb}m"
  else
    # No limit on the container: the machine's own memory still counts (a small board, `docker run` without --memory). The
    # default heap is the smaller of $NO_LIMIT_HEAP and the machine's memory minus the reserve, never below the minimum.
    mt_mb=
    if [ -r "${4:-/proc/meminfo}" ]; then
      kb=$(sed -n 's/^MemTotal:[[:space:]]*\([0-9][0-9]*\)[[:space:]]*kB.*/\1/p' "${4:-/proc/meminfo}" 2>/dev/null | head -1)
      case "$kb" in ''|*[!0-9]*) ;; *) [ "${#kb}" -le 12 ] && mt_mb=$((kb / 1024)) ;; esac
    fi
    if [ -n "$mt_mb" ] && [ $((mt_mb - RESERVE_MB)) -lt "${NO_LIMIT_HEAP%m}" ]; then
      mb=$((mt_mb - RESERVE_MB))
      if [ "$mb" -lt "$MIN_HEAP_MB" ]; then
        mb=$MIN_HEAP_MB
        WHY="no container memory limit found; this machine has $(size_words "$mt_mb") of memory, minus $(size_words "$RESERVE_MB") is below the minimum, so the minimum ${MIN_HEAP_MB}m. Set MODCRON_HEAP to choose"
      else
        WHY="no container memory limit found; this machine has $(size_words "$mt_mb") of memory, minus $(size_words "$RESERVE_MB"). Set MODCRON_HEAP to choose"
      fi
      HEAP="-Xmx${mb}m"
    else
      HEAP="-Xmx$NO_LIMIT_HEAP"
      WHY="no container memory limit found; using a $NO_LIMIT_HEAP heap. Set MODCRON_HEAP, or see README: Raspberry Pi"
    fi
  fi
}
# end heap

choose_heap /sys/fs/cgroup/memory.max /sys/fs/cgroup/memory/memory.limit_in_bytes "${MODCRON_HEAP:-}" /proc/meminfo || die "$WHY"
echo "modcron: heap $HEAP ($WHY)"
# Where the heap comes from, for the server to show (the server reads MODCRON_HEAP_SOURCE).
export MODCRON_HEAP_SOURCE="$WHY"

# The garbage collector, by the heap: Serial below 256 MB (less memory and CPU, no exits at the large-message climb in the measurements of
# 9 Dec; pauses a little longer), G1 from 256 MB up. MODCRON_GC=serial|g1 decides it.
# begin gc (test-heap.sh extracts this block)
# choose_gc <the -Xmx flag> <MODCRON_GC value or empty>: sets GC (serial or g1) and GC_WHY, or returns 1 with the reason in GC_WHY.
choose_gc() {
  v=${1#-Xmx}; num=${v%?}
  case "$v" in *[gG]) mb=$((num * 1024)) ;; *) mb=$num ;; esac
  case "$2" in
    serial) GC=serial; GC_WHY="MODCRON_GC=serial" ;;
    g1) GC=g1; GC_WHY="MODCRON_GC=g1" ;;
    '') if [ "$mb" -lt 256 ]; then GC=serial; GC_WHY="heap $mb MB; set MODCRON_GC=g1 to change"; else GC=g1; GC_WHY="heap $mb MB; set MODCRON_GC=serial to change"; fi ;;
    *) GC_WHY="MODCRON_GC='$2' is not serial or g1."; return 1 ;;
  esac
}
# gc_args: after choose_gc, the collector's options: GC_FLAG (the flag the class-cache check uses) and GC_ARGS (those the server starts with)
gc_args() { if [ "$GC" = serial ]; then GC_FLAG=-XX:+UseSerialGC; GC_ARGS=-XX:+UseSerialGC; else GC_FLAG=-XX:+UseG1GC; GC_ARGS="-XX:+UseG1GC -XX:G1PeriodicGCInterval=300000"; fi; }
# user_gc: a collector the user chose with their own Java options (JAVA_TOOL_OPTIONS, JDK_JAVA_OPTIONS): prints the flag, or returns 1
user_gc() { for a in ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-}; do case "$a" in -XX:+Use*GC) echo "$a"; return 0 ;; esac; done; return 1; }
# end gc
if UGC=$(user_gc); then   # the JVM refuses two collectors: the user's own choice wins, and the log says so
  echo "modcron: collector: $UGC (from your Java options; the entrypoint chooses none)"; GC_FLAG=; GC_ARGS=
else
  choose_gc "$HEAP" "${MODCRON_GC:-}" || die "$GC_WHY"
  echo "modcron: collector: $GC ($GC_WHY)"
  gc_args
fi

# JIT compiler threads on a small heap (dev-lead 11 Dec; figures: container-memory.md): the memory peak outside the heap at start comes from the JIT compiler threads (about 13
# on 20 CPUs); at a heap of 256 MB or less two threads give the same start and warm-up for about 70-100 MB less. Compiling only waits, it can end nothing. The user's own
# -XX:CICompilerCount (JAVA_TOOL_OPTIONS, JDK_JAVA_OPTIONS: read first, the command line would override them) wins, so then none is added. (Outside the gc block: ServerJvm does not know it.)
CI_ARGS=
hv=${HEAP#-Xmx}; hn=${hv%?}; case "$hv" in *[gG]) hmb=$((hn * 1024)) ;; *) hmb=$hn ;; esac
UCI=""; for a in ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-}; do case "$a" in -XX:CICompilerCount=*) UCI=$a ;; esac; done
if [ -n "$UCI" ]; then echo "modcron: compiler threads: ${UCI#-XX:CICompilerCount=} (from your Java options; the entrypoint sets none)"
elif [ "$hmb" -le 256 ]; then CI_ARGS=-XX:CICompilerCount=2; echo "modcron: compiler threads: 2 (small heap, $hmb MB; set -XX:CICompilerCount in your Java options to change)"; fi

# Shared threads for nodes on a machine with one or two CPUs: the JVM's shared pool of threads for nodes (virtual threads) has one thread per CPU,
# so there one or two busy nodes held up every other flow. With four the other flows go on; very heavy work on a 128 MB server may take about 15-20 %
# longer. The user's own -Djdk.virtualThreadScheduler.parallelism (JAVA_TOOL_OPTIONS, JDK_JAVA_OPTIONS) wins, so then none is added; their own
# -XX:ActiveProcessorCount is the number of CPUs the JVM counts, so it is the one compared. CPUs not known: none is added.
# begin cpus (test-heap.sh extracts this block)
# jvm_cpus <cgroup v2 cpu.max> <cgroup v1 cpu.cfs_quota_us> <cgroup v1 cpu.cfs_period_us> <CPUs this process may run on>: prints the CPUs the JVM
# counts (the smaller of the CPUs it may run on and the CPU limit rounded up), or nothing when they are not known
jvm_cpus() {
  n=$4; q=; p=
  case "$n" in ''|*[!0-9]*) return 0 ;; esac
  if [ -r "$1" ]; then { read -r q p < "$1"; } 2>/dev/null || true
  elif [ -r "$2" ] && [ -r "$3" ]; then q=$(cat "$2" 2>/dev/null || true); p=$(cat "$3" 2>/dev/null || true); fi
  case "$q" in ''|*[!0-9]*) ;; *) case "$p" in ''|*[!0-9]*) ;; *)
    if [ "${#q}" -le 15 ] && [ "${#p}" -le 15 ] && [ "$q" -gt 0 ] && [ "$p" -gt 0 ]; then c=$(( (q + p - 1) / p )); [ "$c" -ge "$n" ] || n=$c; fi ;; esac ;; esac
  echo "$n"
}
# choose_parallelism <CPUs from jvm_cpus, or empty> <the user's Java options...>: sets PAR_ARG (the flag to add, or empty) and PAR_WHY (words for the log, or empty)
choose_parallelism() {
  PAR_ARG=; PAR_WHY=; cpus=$1; shift
  for a in "$@"; do
    case "$a" in
      -Djdk.virtualThreadScheduler.parallelism=*) PAR_WHY="${a#*=} (from your Java options; the entrypoint sets none)"; return 0 ;;
      -XX:ActiveProcessorCount=*) v=${a#*=}; case "$v" in ''|*[!0-9]*) ;; *) [ "${#v}" -gt 6 ] || [ "$v" -lt 1 ] || cpus=$v ;; esac ;;
    esac
  done
  case "$cpus" in ''|*[!0-9]*) return 0 ;; esac
  if [ "$cpus" -ge 1 ] && [ "$cpus" -le 2 ]; then
    PAR_ARG=-Djdk.virtualThreadScheduler.parallelism=4
    [ "$cpus" = 1 ] && w="1 CPU" || w="$cpus CPUs"
    PAR_WHY="4 ($w; set -Djdk.virtualThreadScheduler.parallelism in your Java options to change)"
  fi
}
# end cpus
choose_parallelism "$(jvm_cpus /sys/fs/cgroup/cpu.max /sys/fs/cgroup/cpu/cpu.cfs_quota_us /sys/fs/cgroup/cpu/cpu.cfs_period_us "$(nproc 2>/dev/null || true)")" ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-}
[ -z "$PAR_WHY" ] || echo "modcron: shared threads for nodes: $PAR_WHY"

# ---- bundled plugins (PROVISIONAL: to be replaced by a second, read-only plugins folder) --------
# Copies each bundled jar into /data/plugins unless a jar of the same plugin is there already. The plugin id is the
# jar's file name without ".jar" and without a version suffix (GitHub installs are <id>.jar).

install_bundled_plugins() {
  mkdir -p "$DATA/plugins" || die "cannot create $DATA/plugins: is /data writable by uid $(id -u)?"
  for jar in "$APP"/plugins/*.jar; do
    [ -e "$jar" ] || continue
    name=${jar##*/}; id=${name%.jar}; id=${id%%-[0-9]*}
    have=no
    for other in "$DATA/plugins/$id.jar" "$DATA/plugins/$id"-[0-9]*.jar; do
      [ -e "$other" ] && have=yes
    done
    if [ "$have" = no ]; then
      cp "$jar" "$DATA/plugins/$id.jar" || die "cannot copy $name into $DATA/plugins"
      echo "modcron: installed bundled plugin $id"
    elif [ -f "$DATA/plugins/$id.jar" ]; then
      # Replace it only if it is a jar an earlier image put there (its checksum is one an edge image shipped) and
      # this image's differs. A plugin installed by hand, upload or from GitHub has another checksum: left alone.
      old=$(sha256sum "$DATA/plugins/$id.jar" | cut -d' ' -f1); new=$(sha256sum "$jar" | cut -d' ' -f1)
      if [ "$old" != "$new" ] && grep -q "^$old " "$APP/plugins/known-image-plugins.sha256" 2>/dev/null; then
        cp "$jar" "$DATA/plugins/$id.jar" || die "cannot update $id.jar in $DATA/plugins"
        echo "modcron: updated bundled plugin $id to this image's"
      fi
    fi
  done
}
# Cores with the bundled plugins folder (modcron.plugins.bundled-dir) load the image's plugins from /opt/modcron/plugins
# directly; nothing is copied into the volume (build-edge.sh marks such images). Older cores: the copy step above.
BUNDLED_ARG=""
if [ -f "$APP/plugins/.bundled-dir" ]; then
  BUNDLED_ARG="--modcron.plugins.bundled-dir=$APP/plugins"
  mkdir -p "$DATA/plugins" 2>/dev/null || true
else
  install_bundled_plugins
fi

# ---- start ------------------------------------------------------------------
# MODCRON_PUBLIC_URL (and every other MODCRON_<SETTING>) is read by the server itself from the environment, so it stays
# editable from the UI unless set there. Only what this image must own is passed on the command line: the data directory,
# the UI folder, the bundled plugins folder and the example bundle.

# The example flows: a start bundle, which the server applies only if it has never deployed anything (a new data
# directory) and ignores from then on. MODCRON_EXAMPLES=false, or a --modcron.bundle= of your own, leaves them out.
BUNDLE_ARG=""
for f in "$APP"/examples/*; do [ -f "$f" ] && BUNDLE_ARG="--modcron.bundle=$f"; done
[ "${MODCRON_EXAMPLES:-true}" = false ] && BUNDLE_ARG=""
for a in "$@"; do
  case "$a" in --modcron.bundle=*) BUNDLE_ARG="" ;; esac
done

# A setting given twice on the command line is refused by the server: the bundled folder is left out when the arguments name it.
for a in "$@"; do
  case "$a" in --modcron.plugins.bundled-dir=*) BUNDLED_ARG="" ;; esac
done

# -XX:TrimNativeHeapInterval=5000: the JVM hands freed C-allocator memory back to the system every 5 s (from fill measurements
# with the heap filled to its limits). (G1 only, heaps from 256 MB) -XX:G1PeriodicGCInterval=300000: an idle server collects its heap garbage every 5 minutes, so its
# heap in use stops climbing (from an idle-server measurement; it does not fire under load). The only JVM options
# besides the heap and exit-on-out-of-memory.
# Extra certificate authorities: a folder "certificates" in the data volume is trusted besides Java's own (the server reads its
# .pem, .crt and .cer files at start; an empty folder just means Java's own). Not set when the folder is absent, nor when the
# user gives the setting themselves.
if [ -z "${MODCRON_TLS_EXTRA_CERTIFICATES:-}" ] && [ -d "$DATA/certificates" ]; then
  skip=""
  for a in "$@"; do case "$a" in --modcron.tls.extra-certificates=*) skip=1 ;; esac; done
  if [ -z "$skip" ]; then export MODCRON_TLS_EXTRA_CERTIFICATES="$DATA/certificates"; echo "modcron: certificate authorities folder: $DATA/certificates"; fi
fi

# The port the Server API listens on, for the health check (same order as the server: a command-line
# argument, then a Java system property, then the environment, then 8080).
PORT=${SERVER_PORT:-8080}
for a in ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-}; do case "$a" in -Dserver.port=*) PORT=${a#-Dserver.port=};; esac; done
for a in "$@"; do case "$a" in --server.port=*) PORT=${a#--server.port=};; esac; done
case "$PORT" in ''|*[!0-9]*) PORT=8080;; esac
echo "$PORT" > /tmp/modcron-port 2>/dev/null || true

# Native access for plugins: the flag is added when the setting modcron.plugins.native-access names at least one
# plugin. Read as the server does: the environment, then a -D option, then the settings file in the data folder.
NA=${MODCRON_PLUGINS_NATIVE_ACCESS:-}
if [ -z "${MODCRON_PLUGINS_NATIVE_ACCESS+x}" ]; then
  for a in ${JAVA_TOOL_OPTIONS:-} ${JDK_JAVA_OPTIONS:-} "$@"; do
    case "$a" in -Dmodcron.plugins.native-access=*) NA=${a#-Dmodcron.plugins.native-access=};; --modcron.plugins.native-access=*) NA=${a#--modcron.plugins.native-access=};; esac
  done
  if [ -z "$NA" ] && [ -r "$DATA/modcron.properties" ]; then
    NA=$(awk -F= '/^[ \t]*[#!]/ {next} { k=$1; gsub(/[ \t]/,"",k); if (k=="modcron.plugins.native-access") { v=substr($0, index($0,"=")+1); gsub(/\r/,"",v); r=v } } END { print r }' "$DATA/modcron.properties")
  fi
fi
# Java always starts with its native-access switch on (the class cache is made with it, so it must be on in every run, and it silences the JDK's
# warning about the server's own libraries). It grants nothing the server does not check: whether a plugin may use native code is
# the setting above, which the server enforces itself (an unlisted plugin's nodes do not start).
NATIVE_ARG=--enable-native-access=ALL-UNNAMED
# and without the JDK's own warning about the Unsafe memory methods that the server's bundled libraries (the JavaScript engine, zstd) use (modcron-console, dev-lead 14 Dec)
UNSAFE_ARG=--sun-misc-unsafe-memory-access=allow
if [ -n "$(printf '%s' "$NA" | tr -d ', \t\r')" ]; then echo "modcron: native access allowed for: $(printf '%s' "$NA" | tr -d ' \t\r')"; fi

# The class cache: the JDK's cache of the server's classes, made when the image was built (add-class-cache.sh), used when this JVM accepts it with
# these options (it does not depend on the machine: the build check proves it is accepted by older CPUs). Otherwise the server starts without it
# and the log says so in one plain line. MODCRON_CLASS_CACHE=false switches it off.
JAR=$APP/app/modcron-server.jar; CACHE_ARG=; QUIET_ARG=-Xlog:aot=off,cds=off
if [ "${MODCRON_CLASS_CACHE:-true}" != false ] && [ -f "$APP/app/app.aot" ]; then
  if java "$HEAP" $GC_FLAG ${NATIVE_ARG:+"$NATIVE_ARG"} "$UNSAFE_ARG" ${PAR_ARG:+"$PAR_ARG"} -XX:AOTCache="$APP/app/app.aot" -XX:AOTMode=on -Xlog:disable -cp "$JAR" -version >/dev/null 2>&1; then
    CACHE_ARG=-XX:AOTCache=$APP/app/app.aot; echo "modcron: class cache: in use"
  else echo "modcron: class cache: not used (it doesn't match this image or these settings)"; fi
elif [ "${MODCRON_CLASS_CACHE:-true}" = false ]; then echo "modcron: class cache: off (MODCRON_CLASS_CACHE=false)"
fi

# ${X:+...} keeps an empty value from becoming an empty argument.
# SIGTERM/SIGINT go to the server; after one, an exit 75 is not a request to restart. The server runs as a child because of the restart.
STOPPING=0; SPID=
trap 'STOPPING=1; [ -z "$SPID" ] || kill -TERM "$SPID" 2>/dev/null' TERM INT
[ "$STOPPING" = 0 ] || exit 143
T0=$(date +%s)
# The image's tag and "this runs in a container" for the server's start header (only for a server that knows these names)
if [ "$(cat "$APP/LAUNCHER-ENV" 2>/dev/null)" = yes ]; then
  export MODCRON_IN_CONTAINER=true
  if [ -z "${MODCRON_IMAGE_TAG:-}" ]; then t=$(cat "$APP/IMAGE-TAG" 2>/dev/null || true); [ -z "$t" ] || export MODCRON_IMAGE_TAG="$t"; fi
fi
# The known-issues page of this build number and the file naming what the build holds (a core that has these names)
if [ "$(cat "$APP/LAUNCHER-ENV2" 2>/dev/null)" = yes ]; then
  if [ -z "${MODCRON_KNOWN_ISSUES_URL:-}" ]; then u=$(cat "$APP/KNOWN-ISSUES-URL" 2>/dev/null || true); [ -z "$u" ] || export MODCRON_KNOWN_ISSUES_URL="$u"; fi
  if [ -z "${MODCRON_BUILD_MANIFEST:-}" ] && [ -f "$APP/BUILD-MANIFEST.json" ]; then export MODCRON_BUILD_MANIFEST="$APP/BUILD-MANIFEST.json"; fi
fi
java "$HEAP" ${NATIVE_ARG:+"$NATIVE_ARG"} "$UNSAFE_ARG" ${CACHE_ARG:+"$CACHE_ARG"} ${QUIET_ARG:+"$QUIET_ARG"} -Dpolyglot.engine.userResourceCache=/tmp/.polyglot-cache -XX:+ExitOnOutOfMemoryError "-XX:OnOutOfMemoryError=touch $DATA/out-of-memory.marker" -XX:TrimNativeHeapInterval=5000 $GC_ARGS ${CI_ARGS:+"$CI_ARGS"} ${PAR_ARG:+"$PAR_ARG"} -jar "$JAR" \
  --modcron.data-dir="$DATA" \
  --modcron.ui-dir="$APP/ui" \
  ${BUNDLE_ARG:+"$BUNDLE_ARG"} \
  ${BUNDLED_ARG:+"$BUNDLED_ARG"} \
  "$@" &
SPID=$!
[ "$STOPPING" = 0 ] || kill -TERM "$SPID" 2>/dev/null || true
RC=0
while :; do
  wait "$SPID" && RC=0 || RC=$?
  kill -0 "$SPID" 2>/dev/null || break   # a signal ends `wait` early; the server is still there
done
if [ "$RC" = 75 ] && [ "$STOPPING" = 0 ]; then
  if [ $(( $(date +%s) - T0 )) -lt 2 ]; then echo "modcron: the server asked for a restart within 2 seconds of starting: not looping (exit 75)" >&2; exit 75; fi
  echo "modcron: the server asked for a restart (exit 75): starting it again"
  exec "$0" "$@"
fi
# a stop (SIGTERM/SIGINT) that met a restart already under way: it is still a stop, whatever the server's exit code says
[ "$RC" != 75 ] || [ "$STOPPING" = 0 ] || RC=143
exit "$RC"
