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

- Large files: CSV and File Read (lines, chunks) read one page of a file, and refuse a larger file in words instead of
  cutting it. On the smallest server a page is about 4 MiB as the inboxes count it: roughly 3,700 short CSV rows with
  one message per row (the Limit field says 10,000, the page binds first), 1,000 lines, or 16 MiB in chunks. Reading
  large files as a stream is being built and is not in this build.
- Removing a namespace and making a new one with the same id: the new namespace can read the removed one's secrets,
  which stay kept under the id. Until this is fixed, delete a namespace's secrets before deleting it, or do not reuse
  its id.
- JS Function on a small server: two JS Function nodes that each build a very large value at the same moment (for
  example reversing a 1 MB text) can run a 128 MB server out of memory, and it exits. 0.3.0-rc1 has the same limit. A
  fix that stops such a script in words is being built; until then give a small server more memory if scripts handle
  large payloads.
- Not in this build yet: TCP In and UDP In, and listening on a port a node chooses itself. XML, YAML, Zip, Date/Time,
  HTML Extract and Schedule's sun mode are new in this build. A flow's description has no length limit of its own yet.
- HTML Extract: it needs a lot of working memory for a page (about 15 times the page's size). On the smallest server
  (128 MB heap) one page of up to about 4 MiB works alone and two at once only up to about half a MiB each; larger
  ones are refused in words, and the words can say "try again" for a page that will never fit there. A lighter version
  is in the next build.
- Files: flows reach files only in areas the operator names; the image gives one, `files`, at /data/files. With
  MODCRON_FILES_ALLOW_ANY_PATH=true file nodes also take a whole path, anywhere but Modcron's own data. File Write to
  a path taken from a message is your flow's choice; the draft warns when a webhook or other outside input can reach
  such a node.
- Certificates: "Don't check the server's certificate" is on HTTP Request, the MQTT broker service, WebSocket In (when
  it connects out), TCP Out and TCP Request. It is not on the product plugins (Microsoft, Google, WhatsApp).
- Proxy: the server's own calls and HTTP Request use modcron.proxy.* or HTTPS_PROXY, with sign-in. The product plugins
  do not yet take the proxy's sign-in from those settings.
- Plugins: the copies of the Microsoft, Google and WhatsApp plugins in the image are newer than the ones in the public
  catalogue; nothing needs doing. Plugins built for this build's Node API (0.5) do not load on 0.3.0-rc1.
- Clones: a clone's settings are its primary's. Exports made by this build can be imported by 0.3.0-rc1.
- Going back to 0.3.0-rc1 on the same data works. Secrets that nodes and services made themselves (none of the built-
  in nodes make any) are dropped by rc1 at its next change to secrets.
- Going back to an image from before 6 December on the same data: the draft is shown as what is running (changes not
  yet deployed are hidden), and editing the draft there discards them when you come forward again. Deploy, or export
  the draft, before going back.
- Very large configurations: a deploy or a start the server cannot hold is refused in words, and the server stays up.
  One case left: on a server with Native Functions, after deploying a much smaller version than a very large earlier
  one, tidying old versions can still read them whole (seen only above about 20,000 nodes at a 128 MB heap).
- A small server accepts fewer WebSocket and TCP connections at once than a large one, because they are counted
  against memory: about 40 inbound WebSockets at a 128 MB heap, about 280 in a 1 GB container.
  modcron.connections.memory raises it.
- Settings › Server can change server settings, but most take effect only after a restart of the container; the tab
  says which.
- Not checked: real ARM hardware (Raspberry Pi), runs longer than 24 hours, real Microsoft, Google or WhatsApp
  accounts, a real company proxy, Docker itself and host networking (our checks use podman). Tell us what you see.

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

`edge-fdb8aa8`, built 8 December 2026 from:

| Repo | Commit |
|---|---|
| modcron-core | `fdb8aa8ad09b68a1b7d9f826fb00af65325588c9` |
| modcron-ui | `72c1170f20c60eba8d23ad04ee399f6b997d8d68` |
| modcron-nodes | `a165b7846634972756f792637df50f92c447117b` |
| modcron-nodes-microsoft | `c2e455e38af4139a068ba3f57ceb84a2889c9843` |
| modcron-nodes-google | `10e0a92af6a546adc08b8b333a693d0ca62400f2` |
| modcron-nodes-gowa | `90776834f82d9a74048e5a87f2022e752d933b7e` |
| modcron-docker | `97612629b895d0e30003a7c8d63d3256c13c2468` |

Digest `sha256:01fd924a6374887fcb5a1da51776f6bdb16b4272ad64e7cfe75084278983c681` (manifest list, amd64 and arm64).
The server and the image label still say `0.3.0-SNAPSHOT` (the commit is shown beside it).
Earlier: `0.3.0-rc1` = `edge-ce3cf08` (`sha256:54ae16cd…`), `edge-fcf25e1` (`sha256:42609f2f…`), `edge-7b7506a` (`sha256:b3ca789a…`), `edge-6bbdef4` (`sha256:5d9623dd…`), `edge-d117422` (`sha256:4b0302f5…`), `edge-0e2a1aa-r2` (`sha256:07a63732…`), `edge-0e2a1aa` (`sha256:aae4ca40…`).
