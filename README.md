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
   (made at the first start; it can configure the whole server, so keep it to yourself).
3. A new server starts with three example flows already running, in the namespace **Examples**:
   *Every minute* (Schedule → Debug), *Change a message* (Schedule → Change → Debug, every 5 minutes) and
   *Trigger by hand* (Manual → Debug). Their Debug nodes write to the node log.

Works on amd64 and arm64 (`docker` picks the right one).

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

The examples are added only to a server that has never deployed anything. If you delete the Examples namespace they
don't come back by themselves; start with `-e MODCRON_EXAMPLES=false` to begin without them.

A host folder instead of a volume (`-v /srv/modcron:/data`) must be writable by user id 10001
(`chown 10001:10001 /srv/modcron`), and must be on a local disk (the server locks files in it; network shares such as
SMB are not supported).

## Settings

- **`MODCRON_PUBLIC_URL`**: the address your browser uses for the server, if it isn't `http://localhost:8080`
  (another port, another machine, a reverse proxy). Set it, or the UI's changes are refused.
- **`MODCRON_HEAP`**: the Java heap, such as `256m` or `1g` (at least `128m`). Without it the image picks one from the
  container's memory limit (the limit minus 450 MB, at least `128m`). The server itself says at start, and in Settings › About, when the container
  is too small for its heap.
  and says which in its first log line. How much memory Modcron needs is **still being
  measured**: no guidance yet.
- **`MALLOC_ARENA_MAX`** is set to `2` in the image: it reduces the memory the server uses outside the Java heap. The server also returns memory it has freed outside the Java heap to the system every five seconds. Set it yourself with `-e MALLOC_ARENA_MAX=...` to change it.
- Anything after the image name is passed to the server, e.g. `... ghcr.io/modcron/modcron:edge --modcron.time-zone=Europe/London`.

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

- **Plugins:** the image's plugins are copied into `/data/plugins` when they are missing there, and a later image
  updates the ones an earlier image put there. A plugin you installed or updated yourself is left alone, and nothing is
  removed. (The first `edge` also brought a Luumo SOAR plugin: a volume from it keeps that plugin, still loaded and harmless.
  Remove it if you like: `docker exec modcron rm /data/plugins/modcron-nodes-soar.jar`, then `docker restart modcron`.)
- The integration plugins need your own provider accounts and app registrations; nothing is set up for them.
- No documentation yet beyond this page and `/AGENTS.md` on the running server.

## Known issues in this pre-release

What is known to be wrong in this `edge` (each build lists its own):

- Webhook addresses changed: an HTTP In or WebSocket In is now reached at `/hooks/<namespace ID>/<path>`, and renaming
  a namespace no longer changes it. Addresses you used before (by namespace name) keep answering after the update. The
  UI cannot yet list or remove those old addresses, or change a namespace's ID; the Server API can.
- Going back to an image from before 6 December on the same data: the draft is shown as what is running (changes not
  yet deployed are hidden), and editing the draft there discards them when you come forward again. Webhooks answer at
  `/hooks/<namespace name>/…` again while the older image runs. Deploy, or export the draft, before going back.
- Very large configurations can still end the server instead of being refused: opening a draft of more than about
  20,000 nodes on the smallest server (a 128 MB heap; about 45,000 at 256 MB), or deploying more than about 8,000
  nodes there (about 45,000 in a 1 GB container). The container restarts by itself. Saving such a draft is now refused
  in words.
- MQTT: a node stopped within milliseconds of starting, on a broker that accepts connections but never answers, can
  leave a few threads behind (seen about 1 time in 6 to 10 in a test; earlier images did it every time).
- Settings › Server can change server settings, but most take effect only after a restart of the container; the tab
  says which. A setting given in the `docker run` line or as an environment variable cannot be changed from the tab. A
  setting named `modcron.websocket.outbound-bytes` is now `modcron.connections.memory`; the server says so if it meets
  the old name.
- A small server now accepts fewer WebSocket connections at once than before, because they are counted against memory:
  about 40 inbound at a 128 MB heap, about 280 in a 1 GB container. Setting `modcron.connections.memory` raises it.
- Plugins from an older `edge` stay in the data volume's `plugins` folder after an update; the copies that come with
  the image run instead. Nothing needs doing.
- Not checked: real ARM hardware (Raspberry Pi), runs longer than 24 hours, real Microsoft, Google or WhatsApp
  accounts, and Docker itself (our checks use podman). Tell us what you see.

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
- `edge-<commit>` (and `edge-<commit>-r<n>` for a rebuild of the same core commit): one build, never moved. Labels on the image name every commit inside it
  (`com.modcron.*.revision`).

## This build

`edge-7b7506a`, built 5 December 2026 from:

| Repo | Commit |
|---|---|
| modcron-core | `7b7506aa958a154342d3cadc4a9c8b969a6eda6e` |
| modcron-ui | `243be2f17c7e8390881261009579b1af2ab16323` |
| modcron-nodes | `4be58d03d59b42a9e165b410c210023bdaf1b095` |
| modcron-nodes-microsoft | `02c1fb85cc218e074205ca9f28da903209807aa3` |
| modcron-nodes-google | `d24bf75629137aed2efe7677490bc72b2995a755` |
| modcron-nodes-gowa | `a16e069c03a37eb13ec17922b571bbc2bdcd0554` |
| modcron-docker | the image's `com.modcron.docker.revision` label names `f49fbba…`; this repository's history was replaced by one commit on 5 December 2026 (same files, comments tidied) |

Digest `sha256:b3ca789a4a16504236f2bf9c611a2ccec9eac11f931c026271e38ff5ed492633` (manifest list, amd64 and arm64).
Earlier: `edge-6bbdef4` (`sha256:5d9623dd…`), `edge-d117422` (`sha256:4b0302f5…`), `edge-0e2a1aa-r2` (`sha256:07a63732…`), `edge-0e2a1aa` (`sha256:aae4ca40…`).
