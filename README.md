# Modcron (beta, 0.3.x)

**Modcron by [Luumo Factory](https://luumo.ai)** · [modcron.com](https://modcron.com)

**Modcron pre-release. Copyright © 2026 Luumo Factory Limited. All rights reserved. For evaluation and non-commercial use only.**

Modcron is an automation server: **flows** of **nodes** pass **messages** to each other. A trigger (a schedule, an
HTTP request, a trigger by hand) makes a message; each processing node handles it and sends the result on. It runs
headless; the web UI and bots use the same Server API.

> **This is a beta (version 0.3.x).** It may break, and an upgrade to a later version may not keep your data. Use it to try
> Modcron, not for anything you depend on. What is known to be wrong in each version is listed on its known-issues page,
> `https://modcron.com/known-issues/<version>` (the server prints the address at start and shows it in About).
>
> **`latest`** is the version we point you to (now **0.3.210**); **`edge`** is the newest cut, usually a little ahead of it and less proven;
> **`bleeding`** is built from the development branches several times a day. Every image also has its own number tag (`0.3.210`).

## Run it

```
docker run -d --name modcron --restart unless-stopped --stop-timeout 90 \
  -p 127.0.0.1:8080:8080 -p 127.0.0.1:8081:8081 \
  -v modcron-data:/data \
  ghcr.io/modcron/modcron:latest
```

Then:

1. Open **http://localhost:8080/**.
2. Sign in with the **first access key**: `docker exec modcron cat /data/first-access-key.txt`
   (made at the first start; it can configure the whole server, so keep it to yourself). If `/data` is a folder of
   the host (a bind mount), the file belongs to user id 10001 and your own user cannot read it there: use `docker exec`.
3. A new server starts with three example flows already running, in the namespace **Examples**:
   *Every minute* (Schedule → Debug), *Change a message* (Schedule → Change → Debug, every 5 minutes) and
   *Trigger by hand* (Manual → Debug). Their Debug nodes write to the node log.

Works on amd64 and arm64 (`docker` picks the right one).

**From another machine:** the two `-p 127.0.0.1:...` mappings (and the ones in `compose.yaml`) open the ports on this
machine only. To reach the UI from another machine, publish them on the machine's own address (`-p 8080:8080 -p
8081:8081`, or `127.0.0.1:` replaced by that address), or run the container with `--network host`, and set
`MODCRON_PUBLIC_URL` to the address your browser uses (see Settings). With `--network host` the server listens on every
address of the machine unless you give `MODCRON_BIND_ADDRESS` (an IP address of the machine; `127.0.0.1` keeps both
ports to the machine itself). Read "Not for the open internet" below first: anyone who can reach the ports can reach
the server.

## Bleeding: the development image

`ghcr.io/modcron/modcron:bleeding` is built from the development branches several times a day, after a short smoke test
(it starts, the example flow passes a message, the UI's browser checks pass). **It may be broken**, and it is for trying
things out, not for keeping data. Each build also has a tag of its own, `bleeding-<date>-<time>-<core commit>`, which never
moves. The stable image stays `edge`. A bleeding image is built for amd64 only.

Run it with **its own volume and ports**, beside a stable one, and never on the stable one's data (a newer build can change
what it writes):

```
docker run -d --name modcron-bleeding --restart unless-stopped --stop-timeout 90 \
  -p 127.0.0.1:8090:8080 -p 127.0.0.1:8091:8081 \
  -e MODCRON_PUBLIC_URL=http://localhost:8090 \
  -v modcron-bleeding-data:/data ghcr.io/modcron/modcron:bleeding
```

Its address is `http://localhost:8090`; its first access key is in the volume (`docker exec modcron-bleeding cat
/data/first-access-key.txt`). To start over, remove the container and the `modcron-bleeding-data` volume.

## Ports and data

| | |
|---|---|
| `8080` | The UI and the Server API (bots start at `http://localhost:8080/AGENTS.md`) |
| `8081` | HTTP for flows: HTTP In nodes at `/hooks/<namespace ID>/<path>` (the namespace's ID, as the namespace dialog shows it: `default` for the default namespace). Addresses made with a namespace's name by an earlier `edge` keep answering. |
| `/data` | Everything the server keeps: configuration, secrets key, plugins, events. Keep the volume. |
| `/data/files` | The one **file area** the image gives flows (called `files`): File Read, File Write, File Watch and CSV reach files only in areas the operator names. Put files for flows here, or mount a folder there. |
| `/data/certificates` | Optional: your own certificate authorities (`.pem`, `.crt` or `.cer` files). When the folder exists the server trusts them, besides Java's own, for the TLS calls it and its flows make; the start says how many it found. An empty folder changes nothing; a file in it that isn't a certificate stops the start in one line that names the file. |

The container's health check asks the server's own health address on the port the server was given (`--server.port=...` after the image name, or `SERVER_PORT`), not only on 8080.

The examples are added only to a server that has never deployed anything. If you delete the Examples namespace they
don't come back by themselves; start with `-e MODCRON_EXAMPLES=false` to begin without them.

A host folder instead of a volume (`-v /srv/modcron:/data`) must be writable by user id 10001
(`chown 10001:10001 /srv/modcron`), and must be on a local disk (the server locks files in it; network shares such as
SMB are not supported).

## Settings

- **`MODCRON_PUBLIC_URL`**: the address your browser uses for the server, if it isn't `http://localhost:8080`
  (another port, another machine, a reverse proxy). Set it, or the UI's changes are refused.
- **`MODCRON_BIND_ADDRESS`**: the address of this machine that the UI and Server API port and the flows' HTTP port listen
  on; without it, all addresses (`0.0.0.0`). It matters with `--network host` (with `-p`, Docker decides what the host
  publishes). `MODCRON_BIND_ADDRESS=127.0.0.1` keeps both ports to the machine itself.
- **`MODCRON_HEAP`**: the Java heap, such as `256m` or `1g` (at least `128m`). Without it the image picks one from the
  container's memory limit (the limit minus 450 MB, at least `128m`) and says which in its first log line
  (`docker logs modcron 2>&1 | grep 'modcron: heap'`); where it finds no memory limit it takes 512 MB (the first line
  says `no container memory limit found`; on a Raspberry Pi see the next section). The server itself says at start, and
  in Settings › About, when the container is too small for its heap. How much memory Modcron needs is **still being
  measured**. One figure so far: **idle** (the three example flows running, nothing else) on a Raspberry Pi 5 with a
  128 MB heap, Modcron takes about 210 MiB resident (Docker's memory figure for the container: 209 MiB). Flows under load
  need more.
- **`MODCRON_GC`**: the garbage collector. Without it the image picks one from the heap: Serial below 256 MB, G1 from
  256 MB (the first log lines say which: `modcron: collector: ...`). `MODCRON_GC=serial` or `MODCRON_GC=g1` chooses it
  yourself; any other value is refused in words. A `-XX:+Use...GC` flag of your own in `JAVA_TOOL_OPTIONS` or
  `JDK_JAVA_OPTIONS` wins, and the image then adds none.
- **Class cache**: the image carries a cache of the server's loaded classes, made when the image is built (one for each
  of amd64 and arm64), so the server starts about a third faster (the log says `modcron: class cache: in use`). It costs
  about 30 MB more to download. The Java machine uses it only when it matches the image and your settings; otherwise the
  log says `class cache: not used` and the start is normal. `MODCRON_CLASS_CACHE=false` turns it off.
- **Compiler threads**: at a heap of 256 MB or less the image starts the Java machine with two compiler threads
  (`-XX:CICompilerCount=2`): it uses less memory outside the heap at start, and the start is no slower (the log says
  `modcron: compiler threads: 2 (...)`). A `-XX:CICompilerCount` of your own in `JAVA_TOOL_OPTIONS` or `JDK_JAVA_OPTIONS` wins,
  and the image then adds none.
- **`MALLOC_ARENA_MAX`** is set to `2` in the image: it reduces the memory the server uses outside the Java heap. The server also returns memory it has freed outside the Java heap to the system every five seconds. Set it yourself with `-e MALLOC_ARENA_MAX=...` to change it.
- **Installation statistics**: this evaluation image sends anonymous installation statistics to api.modcron.com about ten
  minutes after a start and then once a day: counts and versions, never names, addresses or contents. Settings › Server
  shows exactly what is sent and has the switch; `MODCRON_INSTALLATION_STATISTICS_SEND=false` turns it off from the start.
- **`HTTPS_PROXY` / `HTTP_PROXY` and `NO_PROXY`**: when set, the server's own outbound calls (the plugin catalogue and
  update checks, plugin downloads) go through that proxy, except to the addresses in `NO_PROXY`; or give
  `modcron.proxy.url`. The proxy's password only as `MODCRON_PROXY_PASSWORD`, never in a settings file. The start says
  which proxy it uses and warns if it cannot be reached; the server starts either way. Take care: a proxy variable that
  your platform sets for itself reaches the server too.
- **`MODCRON_PLUGINS_DOWNLOADS=false`**: the server fetches the plugin catalogue from github.com at start; this turns
  that, and every plugin download, off (for a machine that must not call out).
- **`MODCRON_PLUGINS_NATIVE_ACCESS`**: a comma-separated list of plugin ids that may use native code (a plugin that talks
  to hardware, say). Empty or unset: none, and a plugin that needs it does not run its nodes. The same setting can be
  written as `modcron.plugins.native-access` in `/data/modcron.properties`. The image always starts Java with its
  native-access switch on (so the JDK's own warnings about native code stay quiet); this setting decides which plugins
  may use it, and when it names one the log says so (`modcron: native access allowed for: ...`).
- **Scripts folders**: give flows' script nodes a folder of your own scripts with a read-only mount and one setting, for
  example `-v /srv/scripts:/scripts:ro` with `-e MODCRON_SCRIPTS_FOLDERS_TOOLS_PATH=/scripts` (a folder called `tools`).
  A folder that Modcron could write to is refused unless `MODCRON_SCRIPTS_ALLOW_WRITABLE_FOLDERS=true`. Scripts run as
  Modcron's own user (id 10001), with what that user can reach.
- Anything after the image name is passed to the server, e.g. `... ghcr.io/modcron/modcron:latest --modcron.time-zone=Europe/London`.

## On a Raspberry Pi

Modcron's image runs on a Raspberry Pi 5 (64-bit Raspberry Pi OS, Debian 13, Docker 29, 2 GB): it pulled and was healthy in
about 17 s. One thing to do first: **Raspberry Pi OS ignores memory limits** (`--memory`, `mem_limit:`) until memory
control groups are switched on, and then Modcron cannot see its limit, logs `no container memory limit found` and takes a
512 MB heap, or less on a board with little memory (the machine's own memory minus 450 MB, at least 128 MB: a Pi Zero 2 W gets 128 MB). To switch them on:

1. Add `cgroup_enable=memory cgroup_memory=1` to the end of the single line in `/boot/firmware/cmdline.txt` (keep it
   one line), and reboot.
2. **Recreate** the container (a limit is read when the container is created, so `docker compose up -d --force-recreate`
   or `docker rm` and `docker run` again).
3. Check the first log line: `docker logs modcron 2>&1 | grep 'modcron: heap'`. With `--memory 512m` or `mem_limit: 512m`
   it should say `heap -Xmx128m (container memory limit 512 MB minus 450 MB is below the minimum, so the minimum 128m)`.
   If it still says `no container memory limit found`, step 1 did not take effect, or the container is older than it.

Or skip the limit and give the heap yourself: `-e MODCRON_HEAP=128m` (at least `128m`).

## Build numbers and channels

Every published image takes the next **build number** of one line (`0.3.200`, `0.3.201`, ...; `version-line`); `bleeding`, `edge` and
later `latest` are **channels**: names that point at a number and only move up.

- `take-number.sh <core-commit> [note]` takes the next number (a ref `refs/numbers/<line>.<n>` pushed to modcron-core: a second push of
  it is refused). `bleeding.sh` calls it at the start of each pushing build; the image is pushed as `ghcr.io/modcron/modcron:0.3.200` and
  `bleeding` moves to it unless it is already at a higher number. A failed build leaves a gap.
- **The cut** (an edge): take a number for the pins, build both architectures stamped with it, test that image, push it with no channel,
  then promote it:
  ```
  N=$(./take-number.sh <core-commit> "cut: <pins>")
  MODCRON_BUILD_NUMBER=$N TAGBASE=$N CHANNEL=edge CORE=<core-commit> PINS="..." RELEASE_JARS="path=sha ..." ./build-edge.sh
  SMOKE_CHANNEL=edge ./smoke.sh localhost/modcron:$N-amd64 <ui dir> <previous image>      # and the lanes, on the pins
  TAGBASE=$N TAG=$N MOVING= ./push-edge.sh        # pushes 0.3.N only
  ./promote.sh edge $N --main                      # edge (and edge-raspi) by digest, tags v$N on core and ui, main to the pins
  ```
  `promote.sh edge` needs `known-issues/$N.txt` committed here. `latest`: `./promote.sh latest 1.0.N --attest "..."` (from 1.0).
  Pulling back, only on the maintainers' word: `./promote.sh --pull-back edge 0.3.55 --reason "..."`.
- The image carries the address of its known-issues page (`KNOWN-ISSUES-URL`, shown by the server at start and in About) and
  `BUILD-MANIFEST.json` (the commits of the UI, Node API and bundled plugins); `STATS_NO_CHANNEL=1` leaves the baked-in statistics channel out
  once the statistics server accepts that.

## Raspberry Pi image (`latest-raspi`, `edge-raspi`)

`ghcr.io/modcron/modcron:latest-raspi` is the Raspberry Pi image of `latest`; `ghcr.io/modcron/modcron:edge-raspi` (and `edge-raspi-<commit>`) is the same Modcron as `edge` of the same build. Both are for 64-bit
Raspberry Pi OS (arm64 only), with everything the `edge` image has, and two more plugins already in it: **GPIO** (also I2C and SPI) and
**Bluetooth**. **Status: tried on a Raspberry Pi 5 (GPIO in and out, I2C, SPI, Bluetooth scanning, restart); not yet on a Pi 4.**

- **Which hardware it can reach is set by the compose file, not by the image**: an image cannot give itself access to your Pi's
  devices. Start from [`examples/compose.raspi.yml`](examples/compose.raspi.yml): it lists `/dev/gpiochip0`, `/dev/i2c-1`
  and `/dev/spidev0.*` and adds your Pi's group numbers. It does not use `privileged: true`. Take out the lines for devices
  your Pi does not have (Docker will not start a container with a missing device), and switch I2C and SPI on in
  `raspi-config` first.
- **Network.** The compose file uses the Pi's own network (`network_mode: host`), so Modcron is reachable at
  `http://<the Pi's address>:8080` (for example `http://raspberrypi.local:8080`) from any machine on the same network, and flows that
  listen (TCP In, UDP In, SSH In) need no port lines. Set `MODCRON_PUBLIC_URL` in the file to that same address. This opens the
  ports to everything on that network (see "Not for the open internet" below): to keep Modcron to the Pi itself, take out
  `network_mode` and use the commented `127.0.0.1` `ports:` lines. A second Modcron on the same Pi needs other ports: the
  comment in the file shows the `command:` line, and its own volume. On the Pi's own network a port that another program there already uses stops Modcron's start (the log
  names it: `... cannot listen on tcp port ...: Address already in use`); free that port or name another one.
- **Group numbers differ between systems.** Read yours with `stat -c %g /dev/gpiochip0 /dev/i2c-1 /dev/spidev0.0` and put
  them in a `.env` file beside the compose file as `GPIO_GID`, `I2C_GID` and `SPI_GID`.
- **Native code.** The GPIO plugin talks to the Pi's hardware through native code, so this image allows it for
  `modcron-nodes-gpio` and says so in the start log (`native access pre-allowed for ...`). If you set
  `modcron.plugins.native-access` yourself (environment, option or settings file), your list is used as it is.
- **Bluetooth** uses the Pi's own BlueZ through D-Bus; nothing Bluetooth runs inside the container. The compose file mounts
  the folder `/run/dbus` read-only and sets `DBUS_SYSTEM_BUS_ADDRESS`. **One step on the Pi itself:** the Pi's D-Bus decides
  by the user number, as the Pi knows it, and many systems (a fresh Raspberry Pi OS Lite on a Pi Zero 2 W did) let only a user in
  the Pi's `bluetooth` group talk to BlueZ. Without one the plugin says `Can't connect to the host's D-Bus ... Disconnected`.
  `group_add` does not help. Create a user with number 10001 in that group once:
  `sudo useradd -r -u 10001 -g bluetooth -M -s /usr/sbin/nologin modcron-bt`. If the adapter is blocked the plugin says so
  (`rfkill`); unblock it with `sudo rfkill unblock bluetooth` (on a system without `rfkill`, `bluetoothctl power on` or the
  desktop's Bluetooth switch).
- The start log names only the GPIO plugin as pre-allowed because only it uses native code. Bluetooth needs host access of another kind (the D-Bus folder above) and Home Assistant needs the network only.
- Memory is as in the section above: switch on memory control groups, then the heap follows `mem_limit`.

## Updating

Pull the new image and recreate the container on the same `/data` volume; your flows, secrets and settings stay. Export
your flows first while this is a pre-release. The plugins listed under "Plugins included" come with the image, so a flow that uses them keeps running after the update; a copy of one of them you installed yourself is used only when it is newer.

## Stopping

`docker stop -t 90 modcron` (or `--stop-timeout 90` as above): Modcron stops softly, letting each node finish its
current message and saving the messages waiting in inboxes for the next start. Docker's default of 10 s may cut that
short.

**Finding the Java process.** The image's start script runs the server as its child (so that a restart from Settings can start it again with the same container): the process with ID 1 in the container is that script, not Java. To watch the server's memory or CPU, look at the `java` process: `docker top modcron`, or `docker exec modcron pgrep -x java`. A stop signal sent to the container reaches the server.

## Not for the open internet

Don't expose either port to the internet directly. The HTTP listener for flows has not finished its security review.
Keep the ports on `127.0.0.1` (as above) or your own network, and put a reverse proxy with TLS and limits in front if
it must be reached from outside.

## If it doesn't start

- **`/data is not writable by user 10001:10001 …`**: the folder mounted at `/data` belongs to another user or is
  mounted read-only. Use a named volume (`-v modcron-data:/data`), or `chown -R 10001:10001 <folder>`, or run the
  container as the folder's owner (`--user <uid>:<gid>`). The line names the owner and mode it found.
- **`Another Modcron server … is using data directory /data`**: one data directory serves one server; stop the other.
- `docker logs modcron` shows the server's own reason for anything else.
- **Reading the log.** The server's console output (what `docker logs` shows) is plain: the Modcron mark and one header line (version, the image's tag, Node API, Java, heap), then `HH:MM:SS  message` lines, and a ready block with the addresses. `MODCRON_SERVER_LOG_CONSOLE_FORMAT=full` brings back the long lines with class names; `MODCRON_SERVER_LOG_CONSOLE_COLOUR=always` colours the output in `docker logs` (the default `auto` colours only on a terminal; the compose examples set `always`). With `MODCRON_SERVER_LOG_FILE=true` the same log is also written to `server-log/` in the data volume.

## Known limits of `edge`

- **Plugins:** the image's plugins run from inside the image; nothing is copied into `/data/plugins`. A plugin you
  install yourself (from GitHub, a jar or Java source) goes in `/data/plugins`; when it and the image's copy are the same
  plugin, the newer one runs and the server notes that in the Plugins list, with no warning. Nothing is removed on an
  update. (The first `edge` also brought a Luumo SOAR plugin: a volume from it keeps that plugin, still loaded and harmless.
  Remove it if you like: `docker exec modcron rm /data/plugins/modcron-nodes-soar.jar`, then `docker restart modcron`.)
- The integration plugins need your own provider accounts and app registrations; nothing is set up for them.
- No documentation yet beyond this page and `/AGENTS.md` on the running server.

## Known issues in this pre-release

What is known to be wrong in this `edge` (each build lists its own):

- New in this build, and so the least proven parts of it: the palette is grouped by subject (Basics, Flow control,
  Code, Data, Files, Web, Network, Security, Stores, Modcron Server, then one group per plugin), with inputs first and
  outputs last in each group; a plugin can be disabled and enabled again in Settings › Plugins without removing it
  (its nodes say so in words, stay not started and offer "Enable it"; it stays disabled across restarts and image
  upgrades; a plugin given as Java source cannot be disabled yet); Monitor has a first Overview: every running flow as
  a tile, full screen, with its alarms along the bottom (choosing, arranging and saving an overview comes later);
  Monitor's moving dots run more smoothly on pages with many nodes, and a busy computer skips a round of dots rather
  than stuttering; Settings opens on a Summary page: a "Needs attention" box when something needs it, then one row per
  page. Put right: a script ended at its time limit, with its error going to a node that is on hold with a full inbox,
  could stop time limits everywhere and leave the server unable to answer or stop (checked on a real server with 2
  CPUs: the next runaway script is now ended after 2 seconds and a stop takes under a second); the first screen (the
  Terms card is no longer framed in red, and the box for the first-start code shows as soon as the server asks for
  it). Standard nodes 0.14.0 (the palette groups; File Watch as in 0.13.3). S3 0.1.2 (an object is held once in
  memory, not twice). PostgreSQL 0.1.3, Redis 0.1.1 and MongoDB 0.1.1 (a Listen or In node that cannot pass its
  messages on says so with an alarm). This morning's new parts are half a day old: drawings on the canvas, the plugins
  that come with the server (most are beta), the status line under a node. Tell us what you see.
- When the far end of a chain stops taking messages (a Gate on hold, a node that has stopped handling): the Split
  before them gives up the rest of its result at once, in words, and every node between gives up one message per
  result wait (30 seconds by default, `modcron.inboxes.result-wait`), each said in words at its error output; the rest
  keep waiting in their inboxes and flow on when the end moves again. Raise the result wait to keep them longer. Also,
  while inboxes are closed for want of memory, the node working them off can pass on as few as about 40 messages a
  second: slow, nothing lost.
- A server given far more than it suits (the capacity alarm says "… more than the N MB it suits"): where earlier
  builds refused each message at once, this one makes each node wait the result wait for room that cannot come, so the
  server looks stuck (many nodes in alarm, "waiting for room"), delivers nothing, and takes a minute or two to settle
  after the load stops. Nothing is lost without being said. Being put right for the next build (the server will see
  such a standstill within a second).
- Rootless podman with its default network (pasta): under a burst of large request bodies on a small heap, a caller
  the server refuses with "503" can instead see the connection dropped, about one call in ten in our measurement,
  because the server closes while the caller is still sending. With Docker's default bridge, podman's slirp4netns or a
  direct connection every such call got its 503 in words. Not checked: a caller on another machine, a reverse proxy.
- HTTP Response was removed on 13 December. A flow that still has the node keeps running and other changes deploy as
  before, but the node is not started (a warning at the check, a line in the server log), and callers of that flow get
  "504 No answer from the flow in time" after the HTTP In's wait time (30 seconds unless the node sets another) until
  the flow is changed. To change it: delete the HTTP Response node, set Reply on the HTTP In to "connector", and
  connect the node that makes the answer to the HTTP In's reply connector. If the deploy then says messages are
  waiting for the removed node (requests that came in meanwhile), choose "Merge or delete…", delete them, and deploy
  again. An HTTP In saved with Reply "wait" shows it as an older setting; change it to "connector" when you rewire.
- A node or service whose type is no longer installed (a plugin removed, or a type a newer plugin no longer has) does
  not block a deploy when it was already deployed and has not been changed: the deploy goes through with a warning and
  the node stays not started. Messages sent to such a node wait in its inbox; deleting the node asks what to do with
  them.
- Small servers refuse more, and end less: on the default 128 MB heap, work that would not fit is now refused in words
  where earlier builds could stop the server. Measured on this build, one node at a time: no case in our grid of
  standard nodes at their limits ends the server. The price is lower limits at 128 MB than before; more memory lifts
  every one of them. The ones you are most likely to meet:
  - JSON made of very many small values, parsed by HTTP Request or Transform: up to about 1 MB; 2 MB is refused.
  - XML and YAML parse, and CSV read whole as rows: up to about 0.5 to 1 MB (read CSV in pages or by lines).
  - A text file in a non-Latin script read whole: up to about 10 MB (plain ASCII or Latin text: 16 MB, the node's
    limit). Read larger files as lines or as a stream.
  - Sign, Compress, Encrypt and Transform's base64 and text operations on text: about 8 MB; on attachments about
    12 to 16 MB.
  - Unzip and gunzip: a result over about 28 MB is refused (the node's own limit stays 32 MB).
  - Encrypt and Decrypt with a passphrase use 32 MB for the passphrase step itself, so attachments of about 8 MB
    or more are refused; with a key there is no such cost.
  - JS Function: a text over about 6 MB (non-Latin) or 8 MB (plain) is refused. A script that builds a text itself
    from a small message is not limited by this: it gives a result up to the node's cap (about 16 million
    characters).
  - Two texts of about 8 MB held together (a Batch or Join of two) are refused.
- Scripts that build very large values on a small server. A JS Function set to several workers, each returning a large
  result (several MB of JSON) at the same moment, is given its result or refused in words at a 128 MB heap (checked on
  42 real servers under load; none ended). A Native Function is trusted code: the server does not limit the memory it
  uses, and one that builds very large values can end a small server. A JS Function whose script keeps growing an
  array or a set of objects inside one message is stopped in words at the default time limit (1 second), at 128 MB and
  256 MB. With the time limit raised (checked at 60 seconds), such a script can end the server, at 128 MB and at 256
  MB; keep the time limit at its default for scripts that build large values, until a standard nodes release puts this
  right. A script that keeps doubling a text is stopped in words either way. On a 128 MB server a JS Function cannot
  return about 4 MB of JSON made of many small objects (refused in words); the same size as text is fine; the estimate
  behind this is being checked.
- Large JSON requests at 128 MB. A JSON body of 64 KB or more sent to HTTP In reserves the working memory its parsed
  copy needs before it is read. When that memory isn't free, the body is turned away unread with "503 Busy" and a
  Retry-After header; small requests keep their share. Two large requests at once that don't both fit: one is taken,
  the other is asked to retry.
- If you chose the G1 collector at a 128 MB heap yourself (MODCRON_GC=g1, or your own Java options; the image's
  default there is Serial): parsing about 2 MB of XML or 3 MB of YAML made of many small elements can end the server.
  With the image's collector it is refused in words (30 runs).
- If a flow uses the old built-in LLM node: its replacement is in the LLM plugin (Modcron LLM nodes), which is now
  part of the image; such flows run unchanged. A node of a type that has been replaced shows a hint naming its
  replacement.
- Small servers use a different memory collector: below a 256 MB heap the server runs the Serial collector, from 256
  MB the G1 collector. MODCRON_GC=g1 or MODCRON_GC=serial chooses it yourself. Pauses of up to about 0.2 seconds are
  normal on a small server.
- Loops: a message is now stopped only when, after a thousand hops without a wait, it goes three times round a loop
  with nothing about it changed and no wait in between; it leaves by the error output, naming the nodes it circled. A
  loop that changes the message each time round, or waits a second or more each time round, runs for as long as you
  like; after a million hops without a wait the server raises one alarm for the flow and lets it run. A loop that
  legitimately sees the same message each time round (working through a queue of identical items) can switch the
  stopping off in the flow's settings ("Stop loops that make no progress"). The message view of a stopped loop opens
  at the card with the words. A loop that copies messages each time round (a Split inside it) is no longer ended by a
  count: the memory for waiting messages bounds it and its error outputs say so. A loop closed by a Control node's
  "Trigger now" starts a new message each time round and may run at most ten rounds a second: a faster one is stopped
  at the Control node's error output; put a Delay in such a loop.
- Gate: on Hold, messages wait in the Gate's own inbox, so its inbox limit, or else the server's memory for inboxes,
  bounds how much it can hold; when that is reached, senders' messages are refused to their error outputs. Going back
  to an older build forgets each Gate's state.
- Link In and Link Out: streams do not cross a link. If the node after a Link In has no room, the message leaves by
  the Link Out's error output, as a connection's would.
- Clear and reset discards waiting and in-flight messages for good; it shows the numbers first. Restart needs the
  container image or `run.sh` to start the server again; started by a bare `java -jar` the server simply exits with
  code 75.
- Answering many large web requests at once on a small server: with answers of several MB built by a script and a
  dozen callers at once at a 128 MB heap, some callers get 504 or 503 in words while others are served. Nothing is
  lost silently and the server stays up; a larger heap removes it.
- A small server given more work than it can take: besides answering 503 at the door, it can refuse a message one step
  later, after HTTP In has already answered "accepted"; that message leaves by the error output of the node that was
  sending it, in words. Connect error outputs on flows where that matters.
- Waiting messages live in memory: a clean stop or restart saves them and brings them back; a crash or a power cut
  loses what was waiting in inboxes, except for nodes with "Keep waiting messages on disk" switched on (a message that
  is on disk can then arrive twice, never be lost; see the limits of that setting below). Not yet tried with a real
  power cut, only with the process killed.
- Streams: a stream that nothing moves on for 2 minutes is ended (Engine settings, "stream idle", per node; the
  smaller value of the nodes on it counts). When a stream breaks, everything already received is delivered first, then
  the failure; Stream Buffer sends the piece it was holding. Stream in Collect mode: its `ended` message does not yet
  say which rule closed the stream (the node's log does). HTTP Stream In waits 30 seconds for the first byte of an
  answer and HTTP Request 30 seconds for the upstream's status: raise both for slow upstreams such as language models.
- HTTP Request: a GET or HEAD whose connection drops may be sent again by the runtime (up to five times within
  milliseconds); requests that change something (POST, PUT, PATCH, DELETE) are sent once. Do not use GET for something
  that must not happen twice. Outbound requests now say `User-Agent: Modcron/<version>` unless you set one
  (`modcron.http.user-agent` changes it).
- Components: connecting stream and reply connectors of a component in the editor, and reordering its connectors, are
  not there yet. Export and import of a component take JSON, not a zip.
- File Write: a stream holds the file it writes until it ends; a second stream, or a message write, to the same file
  fails in words naming the writer. The hold is inside one server: two servers sharing a folder are not protected from
  each other.
- Going back to an older build: builds before 9 December do not know stream connections, reply connections, labels or
  components; builds before 11 December do not know Link, Gate or Watchdog nodes and refuse to deploy flows that use
  them. Export before going back.
- Plugins: Settings › Plugins › Browse lists the public catalogue. Plugins built for a newer Node API than a server
  has are refused in words ("Update Modcron to use it"); this build has Node API 0.17. A plugin that talks to hardware
  or native code runs its nodes only after you allow it in `modcron.plugins.native-access` and restart. The newer
  plugins in the catalogue are marked beta: most have been run against stand-ins only, not against the real services
  (Microsoft 365 and Google have been tried with real accounts; MCP against the protocol's reference servers).
- The plugins that come with the server, before you set them up: nothing shows until you add one of their nodes. Then
  a node whose service is missing is a red check error, and a service you have added but not yet signed in to or given
  its token shows as not working (red, with a banner) and its nodes may repeat the same line; a few messages still
  name Java errors or say "a LLM". Nothing is wrong: set the service up, or remove the node. Being made calmer.
- Microsoft and Google mail: "send" answers ok when the service has accepted the mail for sending, which is not yet
  delivery. An address that comes from the message must be one address or a list; text holding several addresses is
  refused in words.
- Large files without streams: File Read (lines, chunks) and CSV read one page of a file, and refuse a larger file in
  words instead of cutting it. For large files use File Read's stream output.
- HTML Extract needs about 15 times a page's size in working memory; its default page limit is 2 MB. On a bigger
  server raise "Largest HTML".
- Schedule, cron: an expression that combines a "nearest weekday" day (such as 1W) with a list of weekdays is worked
  out differently from some other cron tools. If you use that combination, check when it actually runs.
- Files: flows reach files only in areas the operator names; the image gives one, `files`, at /data/files. With
  MODCRON_FILES_ALLOW_ANY_PATH=true file nodes also take a whole path, anywhere but Modcron's own data.
- Certificates: "Don't check the server's certificate" is on HTTP Request, the MQTT broker service, WebSocket In (when
  it connects out), TCP Out and TCP Request, and on the WhatsApp plugin. It is not on the Microsoft and Google
  plugins.
- Raspberry Pi: Raspberry Pi OS ignores Docker memory limits until memory cgroups are switched on (README, "On a
  Raspberry Pi"); without that the server takes a 512 MB heap. Checked on a Pi 5 with 2 GB on the 12 December build:
  starts in about 4.8 seconds; 50 nodes for an hour at a 128 MB heap, about 300 MB in use.
- A small server accepts fewer WebSocket and TCP connections and fewer streams at once than a large one, because they
  are counted against memory: about 40 inbound WebSockets and about 27 streams at a 128 MB heap.
  modcron.connections.memory raises it.
- Settings › Server can change server settings, but most take effect only after a restart; the Server page says which,
  and "Restart server" is at the top of it.
- Not checked: runs longer than 24 hours; a real power cut; real WhatsApp, Telegram, Slack, mail or other provider
  accounts by us (Microsoft 365 and Google have been tried with real accounts), and the Agent against a real model;
  the Bridge between two real machines; a real company proxy; a TLS upstream behind HTTP Stream In; the limits above
  with two large jobs at once (they were measured one node at a time); this build on a Raspberry Pi before it was
  published; most of the plugins that now come with the server have met only stand-ins of their services, not the real
  ones. Tell us what you see.
- Sign of a very large text (8 MB of non-ASCII text), two at once on a 128 MB server: such a Sign needs more working
  memory than the server shares out, so it is given only when nothing else large is running; two at once are sometimes
  both refused in words (in our runs about seven times in ten). 7 MB and less, one at a time, or a 256 MB heap, work.
- A read that needs nearly all of a small server's free memory (20 MB of text at 128 MB) may be given once just after
  a deploy and refused in words after it.
- Keys and node actions: actions that look after a credential (Generate key and Replace key on Sign, Encrypt, SSH
  Command and SFTP; Forget host key; Rotate host key on SSH In and SFTP In; Unpair on the Bridge; a service's Sign in
  again) now need what setting that credential directly needs: a Configure key; on a server in locked-down mode a
  whole-server Configure key; in strict locked-down mode they are refused in words. This needs standard nodes 0.10.0,
  SSH 0.5.0 and Bridge 0.2.0 or later; with older versions of those plugins, plain locked-down mode still refuses
  these actions even with a Configure key. Sign's alarm about a missing key still says "in Operate", though Generate
  key needs a Configure key.
- HTTP Request with a streamed answer: when the far end ends the answer early, every line that had reached the node is
  passed on, then the error. If the far end resets the connection, lines still on the way to the server can be lost;
  the error's count of what was passed on stays true.
- On slow or busy hardware the first messages through a JS Function after a deploy could fail with "The script ran
  longer than the time limit" while the script engine started; standard nodes 0.12.0 put this right (starting the
  engine no longer counts). Checked on a Raspberry Pi 5 limited to a quarter of one CPU: no such failures.
- Split, saved nodes: a Split saved before 15 December keeps "Keep the original in each part" on, so each part still
  carries a copy of the whole list. That uses far more memory and leaves less room for the rest of the server. Untick
  the setting if the nodes after it do not read the original.
- S3 nodes (S3 0.1.2): an object read into an attachment or in parts is now held once, not twice. With Download on, S3
  In sends at most 100 objects per poll, so a large bucket is worked through over several polls. Two reads at once of
  very large objects can still end a 128 MB server (see the paragraph on two large reads).
- File Watch (since standard nodes 0.13.3): changes that come while the flow is backed up wait and are sent once, in
  the order the scan found them (not by name or time); at a clean stop up to 1,000 changes (or 256 KB) are kept and
  sent first at the next start, and the rest are dropped: their count is written to the node's log at the stop, which
  cannot be read after the start, so after a restart nothing says how many were lost (being put right); a crash or
  kill keeps none. A stop no longer waits for the flow.
- Services: a server service newly shared with a namespace can be used by a key limited to that namespace only once
  the sharing is deployed; until then the draft check says there is no service of that name. Being put right.
- "Keep waiting messages on disk": an inbox's journal holds at most 256 MB, and while the server is short of memory
  nothing new is written to it. When waiting messages are large (each part of a Split carries what was split in its
  history), only the oldest of a backlog are on disk. The node's count of waiting messages not on disk (its panel: "·
  N not on disk") and an `inbox-journal-full` event say how many are kept in memory only; those would be lost in a
  crash. The next ones are written as the older are handled. One sentence of that event can be wrong in this build:
  after a moment of memory pressure it may say "every older message is on disk" when some are not: go by the count.
  Being put right. After a kill, the start does not say how many messages had not been on disk, and its count of how
  much of a large result had been sent is a lower bound.
- Stopping the server: a Manual trigger started by a Server API call into a node whose inbox is at its own limit and
  is not taking messages (a Gate on hold) makes the call wait, and while calls wait like that a stop of the server
  takes about a minute (it waits for those calls): longer than the time Docker gives a container (10 seconds by
  default), so Docker ends it, which is an unclean stop, and messages waiting in memory are lost. Open the Gate, or
  give that node no inbox limit, before stopping. This is in earlier builds too. Being put right.
- Two reads at once of very large objects or files (about 39 MB or more each, which needs raised limits) can end a
  server with a 128 MB heap; keep "Largest object" and similar limits at their defaults on a small server. In our runs
  two 50 MB downloads at once ended a 128 MB server about one time in five, on this build and on this morning's alike.
  Also in earlier builds. Being put right (the fix is tested and is for the next build).
- On a machine with one or two CPUs, scripts that keep the processor busy (a JS Function in a tight loop, on as many
  workers as there are CPUs or more) hold up the whole server until their time limit ends them: with a 1 second limit,
  the editor, the Server API and `/health` did not answer for 2 to 4 seconds in our runs; a raised time limit makes
  that longer in proportion, and a health check with a short time-out may then restart the container. While they
  compute, a stop of the server does not finish either (in one run with two such scripts and a 120 second limit on 2
  CPUs: no answer from `/health` in 5 seconds, a stop not ended after 100). Keep the time limit low for scripts on
  small machines. Also in earlier builds. Being put right.
- The palette's plugin groups tonight: some of the plugins that come with the server still sit under their own heading
  until their next releases (tomorrow): Email, Push, Slack and Telegram (then under Messaging), RSS (Web), FTP and S3
  (Files), Spreadsheets (Data), MCP (AI); the WhatsApp group reads "WhatsApp (GOWA)", and "LLM (before 0.5)" still
  shows under AI.
- Namespace variables, the access levels, "would have received" and the HTTP exchange capture are not in this build:
  they are for the next one. JS Function has no memory check for a runaway script yet (as in 0.13.3): at a raised time
  limit such a script can end a small server.

## Plugins included

The image carries these plugins, all released versions, ready to use (the plugin list in the UI shows them as bundled):

- **Standard nodes** 0.14.0: The standard nodes: flow control, data, files, web, scripting, MQTT. *Needs:* Nothing for the plugin itself; some nodes talk to outside things (MQTT broker, mail, web) that you supply — not checked node by node.
- **LLM and speech** 0.3.0: Chat models, speech, the Agent nodes. *Needs:* Paid API account at a provider (OpenAI, Anthropic, Gemini, Bedrock, ElevenLabs) or a local OpenAI-compatible server.
- **MCP** 0.2.0: Flows as MCP tools; call other MCP servers. *Needs:* Nothing outside the JVM for its own nodes (agents or MCP servers to talk to).
- **Email** 0.2.0: Receive and send email. *Needs:* A mail account/server (IMAP, SMTP); no JVM extras.
- **SSH** 0.6.1: SSH commands, SFTP, SSH/SFTP server. *Needs:* An SSH server (or none when Modcron is the server).
- **Bridge** 0.5.0: Connect two Modcron servers by one paired encrypted link. *Needs:* Another Modcron server, or an app using Bridge for Java; no account.
- **Telegram** 0.2.0: Telegram bot messages. *Needs:* Telegram bot token (free).
- **RSS and Atom** 0.1.0: RSS/Atom feed items. *Needs:* Nothing (reads feeds from the internet).
- **XLSX** 0.1.0: Read and write Excel workbooks. *Needs:* Nothing.
- **Push** 0.1.0: Push notifications. *Needs:* Pushover (paid app), ntfy or Gotify (self-hostable) account/server.
- **Microsoft 365** 0.6.0: Outlook, Teams, OneDrive/Excel, To Do, Planner via Graph. *Needs:* Microsoft 365 account + Entra app registration (mostly paid tenant).
- **Google** 0.5.2: Gmail, Calendar, Drive, Sheets, Contacts, Tasks. *Needs:* Google account + Google Cloud project/OAuth set-up (free).
- **Slack** 0.1.0: Slack events in, messages out. *Needs:* Slack workspace app (bot token, signing secret) + a public HTTPS address.
- **Home Assistant** 0.1.1: Home Assistant events and actions. *Needs:* A Home Assistant server + long-lived token.
- **S3 storage** 0.1.2: S3 objects and presigned URLs. *Needs:* An S3 or S3-compatible service (AWS paid; MinIO self-hosted).
- **FTP** 0.1.0: FTP/FTPS file get/put/list/watch. *Needs:* An FTP/FTPS server.
- **GOWA (WhatsApp):** send and receive WhatsApp messages through your own self-hosted
  [GOWA](https://github.com/aldinokemal/go-whatsapp-web-multidevice) server. **Untested against a real GOWA server or
  WhatsApp** (only against a fake built from GOWA's API description). GOWA is not an official WhatsApp API: it signs in
  the way WhatsApp Web does, which may break WhatsApp's terms and get the number banned, so use a number you can afford
  to lose. WhatsApp In needs GOWA to reach Modcron's flows port (`WHATSAPP_WEBHOOK=<address>/hooks/<namespace ID><path>`)
  and a webhook secret set both in GOWA (`WHATSAPP_WEBHOOK_SECRET`) and as a Modcron secret; unsigned posts are
  refused. If GOWA runs with `APP_BASIC_AUTH`, put the same user and password in the `gowa` service. Sends are never
  retried, and the preview of a sending node really sends.

The Raspberry Pi image adds **GPIO, I2C, SPI, Shift Out** 0.2.1, **Bluetooth Linux** 0.1.1 (see below). More plugins are in Settings › Plugins › Browse.

The Raspberry Pi image adds **GPIO, I2C, SPI, Shift Out** 0.2.1, **Bluetooth Linux** 0.1.1 (see below). More plugins are in Settings › Plugins › Browse.

## Licence

Modcron pre-release. Copyright © 2026 Luumo Factory Limited. All rights reserved. For evaluation and non-commercial
use only. This covers Modcron's own code and the Luumo Ledger library inside it (`/opt/modcron/LICENSE`).

Third-party software inside the image keeps its own licence: see `/opt/modcron/THIRD-PARTY-NOTICES` and
`/opt/modcron/licenses/` (`docker run --rm --entrypoint cat ghcr.io/modcron/modcron:latest /opt/modcron/THIRD-PARTY-NOTICES`).

## Tags

- `latest`: the version we point you to (0.3.210 now; 0.3.x is a beta): a number that has been `edge`, moved by hand after our checks, never automatically with an `edge`. `latest-raspi` is its Raspberry Pi image (arm64 only).
- `edge`: the newest cut (a numbered build), usually a little ahead of `latest`.
- `0.3.N` and `0.3.N-raspi`: one numbered build, never moved.
- `edge-raspi`: the Raspberry Pi image (arm64 only) of the same build as `edge`; `edge-raspi-<commit>` never moves. Current: `edge-raspi-5fe1df1`, digest `sha256:3fd22de7305539fd1d34dff6017eed7dd71cde911ff5227d5bb3cf929ef56cc6`.
- `0.3.0-rc1`: the first release candidate of 0.3.0, the same image as `edge-ce3cf08`. Never moved.
- `edge-<commit>` (and `edge-<commit>-r<n>` for a rebuild of the same core commit): one build, never moved. Labels on the image name every commit inside it
  (`com.modcron.*.revision`).

## This build

`edge-5fe1df1`, built 17 December 2026 from:

| Repo | Commit |
|---|---|
| modcron-core | `5fe1df1e3ed84c4936c0152cc89694119ca6bf1f` |
| modcron-node-api | `d8c19f1fc09f542a5c9ef38bde6d5c76922f9c28` (Node API 0.17.0) |
| modcron-ui | `1ea1116b78b24914a4f3e10aacfe02d5056e4275` |
| modcron-nodes (standard nodes 0.14.0, tag `v0.14.0`) | `3f541d64f06b27759d9023b82139af0e8b8a1d8e` |
| modcron-nodes-s3 (0.1.2) | `b471b69c30e1efbf9e9089b1372684c75c9c8f7b` |
| modcron-nodes-bridge (0.5.0) | `3951f29352aa81e72772c7b804d1a5db05f3e3af` |
| modcron-docker | `644264fb6d03660ac3e2bde41bf61bb98c068900` |

The 17 plugins in the image are released jars, each checked by its sha256 against `bundled-plugins.txt` (standard nodes 0.14.0 jar sha256
`3adb4943c3f6f4d5bf792cccc093130663f7a5429bbd4f7dc791ed778dda8f4b`, S3 0.1.2 `4bb3763ce41ec6ad79bf14e9933ead7086bf6f5fb98b26f5aa6a7bb90b0bc0f3`, Bridge 0.5.0 `0ae458713cc1cee7b4d80c2ccc8ab6a4b908a0d34f37645f0b1d2f5cad8e91ca`).

Digest `sha256:00b0c691c1f4150591c3cfafe3b36e56243c393504c55cf4245cd6010bb5304a` (manifest list, amd64 and arm64).
The server and the image label still say `0.3.0-SNAPSHOT` (the commit is shown beside it).
Checked on this build: a fresh start, an upgrade from the previous image, an unwritable data folder, the first-start code, the plugin update checks against the plugin catalogue (sequence 27), the browser checks of the editor against the container, and the Raspberry Pi image under emulation. Not checked on this build yet: memory at rest at 1024, 512 and 128 MB, the fill tests and the 40,000-item Split (they run on this published image on a quiet machine after the publish; the figures of this morning's build stand until then).
Earlier: `edge-db92e43` (`sha256:b8845011…`), `edge-9be8761` (`sha256:7edd5896…`), `edge-f7c30e6` (`sha256:703326de…`), `edge-21de861` (`sha256:2a19cdb7…`), `edge-d915636` (`sha256:2b286f59…`), `edge-6788f5c` (`sha256:354ac881…`), `edge-ba04931` (`sha256:7a2c0d64…`), `edge-086d7c7-r2` (`sha256:96144a21…`), `edge-086d7c7` (`sha256:41bb8da6…`, an earlier wording of one known issue), `edge-54767d9` (`sha256:63e474ed…`), `edge-fe56fd0` (`sha256:39963d45…`), `edge-da61507` (`sha256:cf27ac53…`), `edge-4bb7219` (`sha256:a98591a4…`), `edge-f31b476` (`sha256:db2607da…`), `edge-fdb8aa8` (`sha256:01fd924a…`), `0.3.0-rc1` = `edge-ce3cf08` (`sha256:54ae16cd…`), `edge-fcf25e1` (`sha256:42609f2f…`), `edge-7b7506a` (`sha256:b3ca789a…`), `edge-6bbdef4` (`sha256:5d9623dd…`), `edge-d117422` (`sha256:4b0302f5…`), `edge-0e2a1aa-r2` (`sha256:07a63732…`), `edge-0e2a1aa` (`sha256:aae4ca40…`).
