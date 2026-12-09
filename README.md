# Modcron (edge)

**Modcron by [Luumo Factory](https://luumo.ai)** · [modcron.com](https://modcron.com)

**Modcron pre-release. Copyright © 2026 Luumo Factory Limited. All rights reserved. For evaluation and non-commercial use only.**

Modcron is an automation server: **flows** of **nodes** pass **messages** to each other. A trigger (a schedule, an
HTTP request, a trigger by hand) makes a message; each processing node handles it and sends the result on. It runs
headless; the web UI and bots use the same Server API.

> **This is a pre-release (`edge`), built from work in progress.** It may break, and an upgrade to a later image may
> not keep your data. Use it to try Modcron, not for anything you depend on.

## Run it

```
docker run -d --name modcron --restart unless-stopped --stop-timeout 90 \
  -p 127.0.0.1:8080:8080 -p 127.0.0.1:8081:8081 \
  -v modcron-data:/data \
  ghcr.io/modcron/modcron:edge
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
- **`MALLOC_ARENA_MAX`** is set to `2` in the image: it reduces the memory the server uses outside the Java heap. The server also returns memory it has freed outside the Java heap to the system every five seconds. Set it yourself with `-e MALLOC_ARENA_MAX=...` to change it.
- **`HTTPS_PROXY` / `HTTP_PROXY` and `NO_PROXY`**: when set, the server's own outbound calls (the plugin catalogue and
  update checks, plugin downloads) go through that proxy, except to the addresses in `NO_PROXY`; or give
  `modcron.proxy.url`. The proxy's password only as `MODCRON_PROXY_PASSWORD`, never in a settings file. The start says
  which proxy it uses and warns if it cannot be reached; the server starts either way. Take care: a proxy variable that
  your platform sets for itself reaches the server too.
- **`MODCRON_PLUGINS_DOWNLOADS=false`**: the server fetches the plugin catalogue from github.com at start; this turns
  that, and every plugin download, off (for a machine that must not call out).
- **`MODCRON_PLUGINS_NATIVE_ACCESS`**: a comma-separated list of plugin ids that may use native code (a plugin that talks
  to hardware, say). Empty or unset: none, and a plugin that needs it does not run its nodes. The same setting can be
  written as `modcron.plugins.native-access` in `/data/modcron.properties`. When it names a plugin, the image starts the
  server with Java's native-access switch on and says so in its log (`modcron: native access allowed for: ...`).
- **Scripts folders**: give flows' script nodes a folder of your own scripts with a read-only mount and one setting, for
  example `-v /srv/scripts:/scripts:ro` with `-e MODCRON_SCRIPTS_FOLDERS_TOOLS_PATH=/scripts` (a folder called `tools`).
  A folder that Modcron could write to is refused unless `MODCRON_SCRIPTS_ALLOW_WRITABLE_FOLDERS=true`. Scripts run as
  Modcron's own user (id 10001), with what that user can reach.
- Anything after the image name is passed to the server, e.g. `... ghcr.io/modcron/modcron:edge --modcron.time-zone=Europe/London`.

## On a Raspberry Pi

Modcron's image runs on a Raspberry Pi 5 (64-bit Raspberry Pi OS, Debian 13, Docker 29, 2 GB): it pulled and was healthy in
about 17 s. One thing to do first: **Raspberry Pi OS ignores memory limits** (`--memory`, `mem_limit:`) until memory
control groups are switched on, and then Modcron cannot see its limit, logs `no container memory limit found` and takes a
512 MB heap. To switch them on:

1. Add `cgroup_enable=memory cgroup_memory=1` to the end of the single line in `/boot/firmware/cmdline.txt` (keep it
   one line), and reboot.
2. **Recreate** the container (a limit is read when the container is created, so `docker compose up -d --force-recreate`
   or `docker rm` and `docker run` again).
3. Check the first log line: `docker logs modcron 2>&1 | grep 'modcron: heap'`. With `--memory 512m` or `mem_limit: 512m`
   it should say `heap -Xmx128m (container memory limit 512 MB minus 450 MB is below the minimum, so the minimum 128m)`.
   If it still says `no container memory limit found`, step 1 did not take effect, or the container is older than it.

Or skip the limit and give the heap yourself: `-e MODCRON_HEAP=128m` (at least `128m`).

## Stopping

`docker stop -t 90 modcron` (or `--stop-timeout 90` as above): Modcron stops softly, letting each node finish its
current message and saving the messages waiting in inboxes for the next start. Docker's default of 10 s may cut that
short.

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

- New in this build, and so the least proven parts of it: workers (several copies of one node), streams (File Read and
  File Write as streams, Stream Buffer, the Stream node and its Collect mode, HTTP Request's answer and body as
  streams, HTTP Stream In with a streamed answer), the reply connector on HTTP In, wildcard paths (/api/*), labels on
  flows and namespaces, removing a namespace by deploy, TCP In and UDP In and choosing a port, Execute Script, the
  Regex, File and Sign nodes, "Start disabled" (through the Server API; the tick box in the editor follows), plugins
  that bring libraries of their own, and Native Function working in the image (it is now built on a full JDK). Tell us
  what you see.
- JS Function, a change you may notice: a script can no longer set a global or change a built-in. A name used without
  `let`, `const` or `var` is now an error in words on that message, with a warning in Configure before you deploy;
  keep values between messages in context.flow or context.node. In return a call costs about a tenth of what it did.
  The first message after a start, or after a minute idle, takes up to about half a second longer.
- JS Function and Native Function on a small server: scripts that handle large messages can still run a 128 MB server
  out of memory, and it exits. Measured: two flows at once, each with one JS Function doubling a 1 MiB text for six
  senders, end it in about one run in four; at 2 MiB almost every time; one such flow alone does not. A JS Function
  set to several workers does it more readily. The 8 December build behaves the same. Give a small server more memory
  if scripts handle messages of a megabyte or more, and keep Workers at 1 on such nodes. A fix that makes scripts wait
  for memory instead is being tested.
- Answering many large web requests at once on a small server: with answers of several MiB built by a script and a
  dozen callers at once at a 128 MB heap, some callers get 504 or 503 in words while others are served. Nothing is
  lost silently and the server stays up; a larger heap removes it.
- A small server given more work than it can take: besides answering 503 at the door, it can refuse a message one step
  later, after HTTP In has already answered "accepted"; that message leaves by the error output of the node that was
  sending it, in words. Connect error outputs on flows where that matters. In the same state a node's own refusal of a
  message carrying a large attachment can fail to reach its error output (the node's log has it). At a load the server
  carries neither happens.
- A request body made of very many small JSON values (tens of thousands of small objects) takes several times the
  memory the server sets aside for it. On a 128 MB server keep such bodies under about 1 MiB, or raise the heap.
- Streams: a stream that nothing moves on for 2 minutes is ended (Engine settings, "stream idle", per node). Stream in
  Collect mode: its `ended` message does not yet say which rule closed the stream (the node's log does); on a server
  too busy to start a stream within 10 seconds a collected stream can fail, in words. The Stream node runs with one
  worker. HTTP Stream In waits 30 seconds for the first byte of an answer and HTTP Request 30 seconds for the
  upstream's status: raise both for slow upstreams such as language models.
- File Write: a stream holds the file it writes until it ends; a second stream, or a message write, to the same file
  fails in words naming the writer. The hold is inside one server: two servers sharing a folder are not protected from
  each other. Reading a file while it is being appended to gives what has been written so far.
- The File node (rename, move, copy, delete) does not offer "replace" for move and copy in this build; an existing
  target fails or gets a numbered name.
- HTTP In on the reply connector, going back: 0.3.0-rc1 and the 8 December `edge` do not know stream connections,
  reply connections or labels. Started on this build's data they run the flows without them, answer 202 on an HTTP In
  that expected its answer by the connector, and drop those lines from a flow they save. Export before going back.
- Plugins: Settings › Browse plugins lists the public catalogue. The Microsoft, Google and WhatsApp plugins that come
  with this image are newer than the catalogue's 0.4.0 although they show a lower version text; "Update to 0.4.0"
  would replace them with the older release, which works but loses a few small fixes. Leave them until 0.4.1 is
  listed. Plugins built for a newer Node API than a server has are refused in words ("Update Modcron to use it"); this
  build has Node API 0.7. A plugin that talks to hardware or native code (none is listed yet) runs its nodes only
  after you allow it in `modcron.plugins.native-access` and restart.
- Large files without streams: CSV and File Read (lines, chunks) read one page of a file, and refuse a larger file in
  words instead of cutting it. For large files use File Read's stream output.
- HTML Extract needs about 15 times a page's size in working memory; its default page limit is 2 MiB. On a bigger
  server raise "Largest HTML".
- Schedule: a cron expression that combines a "nearest weekday" day (such as 1W) with a list of weekdays is worked out
  differently from some other cron tools. If you use that combination, check when it actually runs.
- Files: flows reach files only in areas the operator names; the image gives one, `files`, at /data/files. With
  MODCRON_FILES_ALLOW_ANY_PATH=true file nodes also take a whole path, anywhere but Modcron's own data.
- Certificates: "Don't check the server's certificate" is on HTTP Request, the MQTT broker service, WebSocket In (when
  it connects out), TCP Out and TCP Request. It is not on the Microsoft, Google and WhatsApp plugins.
- Proxy: the server's own calls and HTTP Request use modcron.proxy.* or HTTPS_PROXY, with sign-in. The Microsoft,
  Google and WhatsApp plugins and the LLM node do not yet take the proxy's sign-in from those settings.
- Raspberry Pi: Raspberry Pi OS ignores Docker memory limits until memory cgroups are switched on (README, "On a
  Raspberry Pi"); without that the server takes a 512 MB heap. Checked on a Pi 5 with 2 GB, on the previous build: 50
  nodes for an hour at a 128 MB heap, about 265 MB in use.
- A small server accepts fewer WebSocket and TCP connections and fewer streams at once than a large one, because they
  are counted against memory: about 40 inbound WebSockets and about 27 streams at a 128 MB heap.
  modcron.connections.memory raises it.
- Very large configurations: a deploy or a start the server cannot hold is refused in words, and the server stays up.
- Settings › Server can change server settings, but most take effect only after a restart of the container; the tab
  says which.
- Not checked: runs longer than 24 hours; real Microsoft, Google, WhatsApp, Telegram or SOAR accounts; a real company
  proxy; a TLS upstream behind HTTP Stream In; this exact image on ARM (a test build of nearly the same code started
  and ran scripts on a Pi 5). Tell us what you see.

## Plugins included

- **Standard nodes:** Schedule, HTTP In and HTTP Request, Change, Router, Split, Join, JS Function and more.
- **Microsoft 365:** mail, calendar, contacts, files, Excel, Teams, To Do, Planner and other Microsoft Graph calls (needs
  your own Microsoft app registration).
- **Google:** Gmail, Calendar, Contacts, Drive, Sheets, Tasks and other Google API calls (needs your own Google OAuth
  client).
- **GOWA (WhatsApp):** send and receive WhatsApp messages through your own self-hosted
  [GOWA](https://github.com/aldinokemal/go-whatsapp-web-multidevice) server. **Untested against a real GOWA server or
  WhatsApp** (only against a fake built from GOWA's API description). GOWA is not an official WhatsApp API: it signs in
  the way WhatsApp Web does, which may break WhatsApp's terms and get the number banned, so use a number you can afford
  to lose. WhatsApp In needs GOWA to reach Modcron's flows port (`WHATSAPP_WEBHOOK=<address>/hooks/<namespace ID><path>`)
  and a webhook secret set both in GOWA (`WHATSAPP_WEBHOOK_SECRET`) and as a Modcron secret; unsigned posts are
  refused. If GOWA runs with `APP_BASIC_AUTH`, put the same user and password in the `gowa` service. Sends are never
  retried, and the preview of a sending node really sends.

## Licence

Modcron pre-release. Copyright © 2026 Luumo Factory Limited. All rights reserved. For evaluation and non-commercial
use only. This covers Modcron's own code and the Luumo Ledger library inside it (`/opt/modcron/LICENSE`).

Third-party software inside the image keeps its own licence: see `/opt/modcron/THIRD-PARTY-NOTICES` and
`/opt/modcron/licenses/` (`docker run --rm --entrypoint cat ghcr.io/modcron/modcron:edge /opt/modcron/THIRD-PARTY-NOTICES`).

## Tags

- `edge`: the latest pre-release build.
- `0.3.0-rc1`: the first release candidate of 0.3.0, the same image as `edge-ce3cf08`. Never moved.
- `edge-<commit>` (and `edge-<commit>-r<n>` for a rebuild of the same core commit): one build, never moved. Labels on the image name every commit inside it
  (`com.modcron.*.revision`).

## This build

`edge-f31b476`, built 9 December 2026 from:

| Repo | Commit |
|---|---|
| modcron-core | `f31b476ab38e7711346ddd350ffd4dab1f169a79` |
| modcron-node-api | `4a1193e52db7cc25cd1e0344bd1cacdb51cf90e3` (Node API 0.7.0) |
| modcron-ui | `45f980f72ae374650fe7154963690b280c93e960` |
| modcron-nodes | `e4b1654e726f75668db8d50dddcda42c7ee87fe9` |
| modcron-nodes-microsoft | `2dad39c0039cb52b932831eeafc95232cd7140db` |
| modcron-nodes-google | `2befd134345c98a59fd35d2e634fc0eb082db7f3` |
| modcron-nodes-gowa | `b39be35726064a56c1c506ddc7431b884e86fcb1` |
| modcron-docker | `b5550f7b77fa3d11d01e44b10740a621d5e5bb31` |

Digest `sha256:db2607da9e7e1d6fe5f8cd4678267896979ccda49d383afb8d3600b1e1c6ca09` (manifest list, amd64 and arm64).
The server and the image label still say `0.3.0-SNAPSHOT` (the commit is shown beside it).
Earlier: `edge-fdb8aa8` (`sha256:01fd924a…`), `0.3.0-rc1` = `edge-ce3cf08` (`sha256:54ae16cd…`), `edge-fcf25e1` (`sha256:42609f2f…`), `edge-7b7506a` (`sha256:b3ca789a…`), `edge-6bbdef4` (`sha256:5d9623dd…`), `edge-d117422` (`sha256:4b0302f5…`), `edge-0e2a1aa-r2` (`sha256:07a63732…`), `edge-0e2a1aa` (`sha256:aae4ca40…`).
