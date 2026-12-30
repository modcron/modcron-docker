# Modcron (beta)

**Modcron by [Luumo Factory](https://luumo.ai)** · [modcron.com](https://modcron.com)

**Modcron pre-release. Copyright © 2026 Luumo Factory Limited. All rights reserved. For evaluation and non-commercial use only.**

Modcron is an automation server: **flows** of **nodes** pass **messages** to each other. A trigger (a schedule, an
HTTP request, a trigger by hand) makes a message; each processing node handles it and sends the result on. It runs
headless; the web UI and bots use the same Server API.

> **This is a beta.** It may break, and an upgrade to a later version may not keep your data. Use it to try
> Modcron, not for anything you depend on. What is known to be wrong in each version is listed on its known-issues page,
> `https://modcron.com/known-issues/<version>` (the server prints the address at start and shows it in About).
>
> **`latest`** is the version we point you to; **`edge`** is the newest version, usually a little ahead of it and less proven;
> **`bleeding`** is built from the development branches several times a day. Every image also has its own number tag (`26.12.0`).

## Run it

```
docker run -d --name modcron --restart unless-stopped --stop-timeout 90 --pids-limit 16384 \
  -p 127.0.0.1:8080:8080 -p 127.0.0.1:8081:8081 \
  -v modcron-data:/data \
  ghcr.io/modcron/modcron:latest
```

Then:

1. Open **http://localhost:8080/**.
2. Connect with the **first-start code** the server printed: `docker logs modcron` (look for "First start?"; the
   code lasts 15 minutes; a new one is printed when it runs out). No code after an upgrade? Use the
   **first access key**: `docker exec modcron cat /data/first-access-key.txt` (made at the first start; it can configure the whole
   server, so keep it to yourself). If `/data` is a folder of the host (a bind mount), the file belongs to user id 10001 and
   your own user cannot read it there: use `docker exec`.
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
docker run -d --name modcron-bleeding --restart unless-stopped --stop-timeout 90 --pids-limit 16384 \
  -p 127.0.0.1:8090:8080 -p 127.0.0.1:8091:8081 \
  -e MODCRON_PUBLIC_URL=http://localhost:8090 \
  -v modcron-bleeding-data:/data ghcr.io/modcron/modcron:bleeding
```

Its address is `http://localhost:8090`; its first-start code is in `docker logs modcron-bleeding` (look for "First start?"), its first access key in the volume (`docker exec modcron-bleeding cat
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
about 17 s. Memory first: **Raspberry Pi OS ignores memory limits** (`--memory`, `mem_limit:`) until memory
control groups are switched on. Without a limit Modcron logs `no container memory limit found` and takes a 512 MB heap
on a machine with more than 1 GB of memory; on a 1 GB board or smaller the machine's own memory minus 450 MB, at least 128 MB (a
1 GB board reports a little under 1 GB, so expect a heap of about 450 to 500 MB; a Pi Zero 2 W gets 128 MB). That is fine as it is. **You only need the steps below if you want to set a memory limit.** To switch memory control groups on:

1. Add `cgroup_enable=memory cgroup_memory=1` to the end of the single line in `/boot/firmware/cmdline.txt` (keep it
   one line), and reboot.
2. **Recreate** the container (a limit is read when the container is created, so `docker compose up -d --force-recreate`
   or `docker rm` and `docker run` again).
3. Check the first log line: `docker logs modcron 2>&1 | grep 'modcron: heap'`. With `--memory 1g` or `mem_limit: 1g`
   it should say `heap -Xmx574m (container memory limit 1.0 GB minus 450 MB)`.
   If it still says `no container memory limit found`, step 1 did not take effect, or the container is older than it.

Or skip the limit and give the heap yourself: `-e MODCRON_HEAP=512m` (at least `128m`).

## Build numbers and channels

Every published image takes the next **build number** of one line (`0.3.200`, `0.3.201`, ...; `version-line`); `bleeding`, `edge` and
later `latest` are **channels**: names that point at a number and only move up.

- `take-number.sh <core-commit> [note]` takes the next number (a ref `refs/numbers/<line>.<n>` pushed to modcron-core: a second push of
  it is refused). `bleeding.sh` calls it at the start of each pushing build; the image is pushed as `ghcr.io/modcron/modcron:0.3.200` and
  `bleeding` moves to it unless it is already at a higher number. A failed build leaves a gap.
- **0.3.211 is the one number whose ledger ref names another commit:** it names core `8bb03124…`, because a bleeding build took the ref before the cut's number was entered; the published `0.3.211` image was built from core `b6b73b9e…` (its image labels and the git tag `v0.3.211` say so) and was never touched. The ledger only records that a number is taken; what a number is, is read from the image labels, the git tag and `channels.json`.
- **0.3.213: published, never promoted.** Its arm64 image lost its health check in a restore of a local backup; superseded by `0.3.214` (the same commits, built again by the build script). `edge` never pointed to it.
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
- The image carries the address of its known-issues page (`KNOWN-ISSUES-URL`, printed at start as "known issues of this version" and shown by the server in About; the smoke test fails an image with more than that address in it) and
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
- Memory is as in the section above: without a limit the heap follows the Pi's own memory (512 MB on a Pi with more than 1 GB, less on a smaller board); if you set `mem_limit`, switch on memory control groups first, then the heap follows it.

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

## Known limits

- **Plugins:** the image's plugins run from inside the image; nothing is copied into `/data/plugins`. A plugin you
  install yourself (from GitHub, a jar or Java source) goes in `/data/plugins`; when it and the image's copy are the same
  plugin, the newer one runs and the server notes that in the Plugins list, with no warning. Nothing is removed on an
  update. (The first `edge` also brought a Luumo SOAR plugin: a volume from it keeps that plugin, still loaded and harmless.
  Remove it if you like: `docker exec modcron rm /data/plugins/modcron-nodes-soar.jar`, then `docker restart modcron`.)
- The integration plugins need your own provider accounts and app registrations; nothing is set up for them.
- No documentation yet beyond this page and `/AGENTS.md` on the running server.

## Known issues

What is known to be wrong in each version is on its own page, `https://modcron.com/known-issues/<version>` (for example
`https://modcron.com/known-issues/26.12.0`). The server prints the address of its version at start and shows it in About, so the
page you read is the one for the version you run. The image carries only that address (one line, `KNOWN-ISSUES-URL`), never the list itself: a list inside an image could not be corrected after the image is published.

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

- `latest`: the version we point you to (Modcron is a beta): an image that we move by hand after our checks, never automatically with an `edge`. `latest-raspi` is its Raspberry Pi image (arm64 only).
- `edge`: the newest version (a numbered image), usually a little ahead of `latest`.
- `0.3.N` / `26.12.0` and their `-raspi`: one numbered image, never moved. Up to Modcron 0.3.294 the numbers were 0.3.N; from 26.12.0 on they begin with the year and the month, as in 26.12.3001: then the day and the build of that day.
- `edge-raspi`: the Raspberry Pi image (arm64 only) of the same version as `edge`; `edge-raspi-<commit>` never moves. Current: `edge-raspi-5fe1df1`, digest `sha256:3fd22de7305539fd1d34dff6017eed7dd71cde911ff5227d5bb3cf929ef56cc6`.
- `0.3.0-rc1`: the first release candidate of 0.3.0, the same image as `edge-ce3cf08`. Never moved.
- `edge-<commit>` (and `edge-<commit>-r<n>` for a rebuild of the same core commit): one image, never moved. Labels on the image name every commit inside it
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
