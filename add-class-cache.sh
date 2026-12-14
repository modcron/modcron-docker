#!/bin/bash
# Puts the JDK's class cache INSIDE each architecture's image (so a start can use it at any memory limit):
#   ./add-class-cache.sh <local tag base, as built by build-edge.sh, e.g. test-aotimg-f31b476>
# For each of amd64 and arm64: mount the image, run the server once in record mode (stopped by us, which writes a configuration), run a separate JVM
# to create the cache from it, write it to /opt/modcron/app/app.aot, commit the container back to the same local tag, and rebuild the manifest list.
# The create step turns off the cache of generated machine code (adapters, stubs): that part records the CPU features of the machine that made it and the
# JVM refuses the whole cache on a CPU without them (a Pi 5 refused one made under qemu's emulated CPU: 9 Dec). The class data is portable.
# arm64 cannot run natively here: qemu-user is called explicitly in the chroot (no binfmt needed). The record run needs about 600 MB and the create
# step about 500 MB, one after the other, on THIS host only; the cache is only read when the image runs. Pushes nothing.
set -uo pipefail
TB=${1:?local tag base}; S="sudo buildah --storage-driver vfs"; IMAGE=${IMAGE:-localhost/modcron}
JAVA=/opt/java/openjdk/bin/java; JAR=/opt/modcron/app/modcron-server.jar; NA="--enable-native-access=ALL-UNNAMED --sun-misc-unsafe-memory-access=allow"
die() { echo "add-class-cache: $*" >&2; exit 1; }
for a in ${ARCHS:-amd64 arm64}; do
  echo "== $a $(date -u +%T)"
  c=$($S from --platform linux/$a "$IMAGE:$TB-$a" | tail -1); m=$($S mount "$c") || die "cannot mount"
  sudo mkdir -p "$m/tmp/cc" && sudo chmod 777 "$m/tmp/cc"
  # the machine-code part of the cache is left out at record and at create time (see above); arm64 is trained under the plainest core qemu knows (Cortex-A53)
  NOCODE="-XX:+UnlockDiagnosticVMOptions -XX:-AOTAdapterCaching -XX:-AOTStubCaching"
  if [ "$a" = arm64 ]; then sudo cp /usr/bin/qemu-aarch64-static "$m/usr/bin/"; Q=/usr/bin/qemu-aarch64-static; E="env QEMU_CPU=cortex-a53"; else Q=; E=; fi
  port=$((30000 + RANDOM % 20000))
  ( sudo $E chroot "$m" $Q $JAVA -Xmx128m $NA $NOCODE -XX:AOTMode=record -XX:AOTConfiguration=/tmp/cc/app.aotconf -Xlog:disable -jar $JAR \
      --modcron.data-dir=/tmp/cc/d --modcron.ui-dir=/opt/modcron/ui --modcron.plugins.bundled-dir=/opt/modcron/plugins \
      --modcron.bundle=/opt/modcron/examples/examples.modcron-namespace.json --server.port=$port --modcron.flow-listener-port=$((port+1)) > /tmp/add-cc-$a.log 2>&1 & )
  up=0; for i in $(seq 1 600); do curl -sf --max-time 3 http://localhost:$port/api/v1/health 2>/dev/null | grep -q '"up"' && { up=1; break; }; sleep 1; done
  [ $up = 1 ] || { tail -5 /tmp/add-cc-$a.log; die "the record run of $a did not start"; }
  sleep 3
  pid=; for q in $(ls /proc | grep -E '^[0-9]+$'); do tr '\0' ' ' < /proc/$q/cmdline 2>/dev/null | grep -q -- "AOTMode=record.*--server.port=$port" && ! tr '\0' ' ' < /proc/$q/cmdline 2>/dev/null | grep -q -- 'chroot\|sudo' && pid=$q; done 2>/dev/null
  [ -n "$pid" ] || die "cannot find the record run of $a"
  sudo kill -TERM "$pid"; for i in $(seq 1 300); do [ -d /proc/$pid ] || break; sleep 1; done
  sudo test -s "$m/tmp/cc/app.aotconf" || die "no AOT configuration written for $a"
  sudo $E chroot "$m" $Q $JAVA -Xmx128m $NA $NOCODE -XX:AOTMode=create -XX:AOTConfiguration=/tmp/cc/app.aotconf -XX:AOTCache=/opt/modcron/app/app.aot -cp $JAR 2>&1 | tail -1
  sudo test -s "$m/opt/modcron/app/app.aot" || die "no cache created for $a"
  # Build check: the cache must be accepted by CPUs older than the one it was made on (so a JDK that ties another part of the cache to the CPU fails
# this build, not a user's start). arm64: qemu's oldest and middle Raspberry Pi cores and the Pi 5's (Cortex-A53, A72, A76). x86: no CPU model to emulate here, so
# the JVM's CPU features are masked down to plain SSE2 without AES/SHA (a stand-in for the oldest x86-64 we could meet), and AVX limited.
  # The cache is made under the default collector (G1) and must serve the other ones too (the entrypoint picks Serial below a 256 MB heap):
  for gc in -XX:+UseSerialGC -XX:+UseG1GC; do
    sudo chroot "$m" $Q $JAVA -Xmx128m $gc $NA -XX:AOTCache=/opt/modcron/app/app.aot -XX:AOTMode=on -Xlog:disable -cp $JAR -version >/dev/null 2>&1 \
      || die "the $a cache is refused under the collector $gc"; echo "  accepted under the collector $gc"
  done
  if [ "$a" = arm64 ]; then
    for cpu in cortex-a53 cortex-a72 cortex-a76; do
      sudo env QEMU_CPU=$cpu chroot "$m" $Q $JAVA -Xmx128m $NA -XX:AOTCache=/opt/modcron/app/app.aot -XX:AOTMode=on -Xlog:disable -cp $JAR -version >/dev/null 2>&1 \
        || die "the $a cache is refused under the emulated CPU $cpu"; echo "  accepted under qemu CPU $cpu"
    done
  else
    for mask in "-XX:UseAVX=0 -XX:UseSSE=2 -XX:-UseAES -XX:-UseSHA" "-XX:UseAVX=1"; do
      sudo chroot "$m" $JAVA -Xmx128m $NA -XX:+UnlockDiagnosticVMOptions $mask -XX:AOTCache=/opt/modcron/app/app.aot -XX:AOTMode=on -Xlog:disable -cp $JAR -version >/dev/null 2>&1 \
        || die "the $a cache is refused with the CPU features masked ($mask)"; echo "  accepted with CPU features masked: $mask"
    done
  fi
  sudo chmod a+r "$m/opt/modcron/app/app.aot"; sudo rm -rf "$m/tmp/cc" "$m/tmp/hsperfdata_root" "$m/usr/bin/qemu-aarch64-static"
  sudo ls -la "$m/opt/modcron/app/app.aot" | awk '{print "cache", $5, "bytes"}'
  $S umount "$c" >/dev/null 2>&1; $S commit --format docker "$c" "$IMAGE:$TB-$a" >/dev/null || die "commit failed for $a"; $S rm "$c" >/dev/null 2>&1
done
$S manifest rm "$IMAGE:$TB" 2>/dev/null || true
$S manifest create "$IMAGE:$TB" >/dev/null
for a in ${ARCHS:-amd64 arm64}; do $S manifest add "$IMAGE:$TB" "containers-storage:$IMAGE:$TB-$a" >/dev/null; done
echo "class cache added: $IMAGE:$TB ($(date -u +%T))"
