# Diablo II online through a relay

The game's own TCP/IP games need the host to take connections on TCP 4000, which means a router forward, a firewall
rule, or both. **Online Server** (the launch window's Multiplayer, Type) plays the same games through a relay instead:
every player's game dials out to it, so nobody opens anything. No relay is built into the app: the player names one,
or uses a group's lobby, or starts one on their own Edgegap account.

## Pieces

| Piece | Where |
|---|---|
| The relay | `recomp/relay/d2relay.py` (Python standard library only), with its `Dockerfile`, `fly.toml` and `edgegap.json` |
| The game's side | `recomp/runtime/win32/relay.c`, hooked into `winsock.c` (bind, connect, listen, close) and `net_ole.c` (WSAStartup) |
| The launch window's rows | `recomp/host/launcher_relay.m` (included by `launcher.m`), with `edgegap_client.m` for Edgegap and the lobby |
| Starting one by hand | `scripts/edgegap-deploy`, `scripts/edgegap-stop` (`recomp/relay/edgegap.py`) |
| Building its image for Edgegap | `.github/workflows/edgegap-server.yml`, on a `server-v*` tag |

## Launch window: Multiplayer, Type: Online Server

Only the rows the choice needs are shown (Group and Router are the game list's, and are hidden):

| Row | What it does |
|---|---|
| **Server** | Where the relay is. **Fly.io**: an address (`name.fly.dev`, a bare Fly app name, or `host:port`), yours or a friend's. **Edgegap**: a running Edgegap relay's `host:port`. **Edgegap Lobby**: your group's lobby starts a relay near the host and tells joiners where it is and the room code; nobody needs an Edgegap account. **Your Edgegap**: Play as host starts a relay near you on your own account |
| **Relay** | The relay's address: press it and paste (⌘V). Shown for Fly.io and Edgegap, and for a joiner with Your Edgegap (the host's relay) |
| **Lobby** | The lobby's address and passphrase (one sheet). The passphrase stays on this Mac |
| **Edgegap** | Your API token (Edgegap: User Settings, Tokens), and the app and version (`diablo-2-relay`, `v1`). The token stays on this Mac |
| **Room** | Host a Room, or Join a Room |
| **Room Code** | Host: your code, made for you (press for a new one); tell friends. Join: the host's code (with a lobby it can stay empty: the lobby knows it) |
| **Your Relay** | Shown while a relay you started on your account is running: Stop It |

In the game: the host picks TCP/IP Game, Host Game. A joiner picks TCP/IP Game, Join Game: the list shows the room
("Online server (relay)"); Join types its address (127.0.0.1) and connects through the relay.

With Your Edgegap, Play shows the relay's address and the room code once it is ready (**Copy and Play** puts both on
the clipboard to send to friends). When the game ends, the launch window's process (waiting without a window) offers
to stop the relay; Quit in the launch window offers the same. Edgegap bills a relay while it runs; it also stops
itself after ten minutes with nobody on it.

The passphrase and the token are kept in `~/Library/Application Support/Diablo II Launcher/edgegap.json`, readable by
you alone: never in `launcher.plist`, a log, a crash report or the game's environment. A crash report replaces the
relay's and the lobby's addresses with `(server)`.

## Runtime settings (the launch window sets them)

| Variable | Meaning |
|---|---|
| `D2_RELAY` | The relay, `host[:port]` (port 4000 when none is given) |
| `D2_ROOM` | `host`, or the room code to join |
| `D2_RELAY_CODE` | Host: the room code to ask for (shown in the launch window before the game starts) |
| `D2_RELAY_BUILD` | The first 16 hex digits of `Game.exe`'s SHA-256: the relay keeps different builds apart |
| `D2_RELAY_NAME` | The host's name, for the relay's log |
| `D2_RELAY_STATUS` | A file rewritten with `state=`, `room=`, `players=`, `message=` lines |
| `D2_RELAY_LOCAL_PORT` | A joiner's listener on 127.0.0.1 (4010) |

With them set, the serverless game list, the DHT, the router forward and UDP 4000 are all off, and every socket the
game binds is bound to 127.0.0.1: nothing of the game is reachable from outside the Mac.

## What the bridge does

- **Host:** when the game listens on TCP 4000 (Host Game), a thread dials the relay, sends `D2R1 host <build> <code>
  <name>` and gets the room. Each joiner the relay announces becomes one local connection to the game's port; bytes
  are carried both ways. Closing the game's listening socket closes the room.
- **Joiner:** from the first WSAStartup a thread listens on 127.0.0.1:4010. The game's connect to port 4000 (any
  address: the room in the Join Game list types 127.0.0.1) goes there, and each connection becomes `D2R1 join <code>
  <build>` on the relay.
- The pumps never block on a send: each side has a queue, and a side past 256 KiB is not read until it drains.

## Wire protocol (D2R1)

The Rainbow Six port's relay protocol with its own magic word: TCP frames `[u8 type][u8 peer][u16 length, big-endian]
[payload]`, payload at most 4096 bytes. Types: 01 HELLO, 02 ROOM, 03 OPEN, 04 DATA, 05 CLOSE, 06 PING, 07 PONG,
08 ERROR (`no such room`, `room full`, `room code in use`, `bad room code`, `version: ...`, `too many wrong codes, wait
a minute`, `relay full, try again later`). Room codes are 6 characters from `BCDFGHJKMPQRTVWXY2346789`. Limits: 15
joiners a room, 60 s of silence drops a connection, per address 32 connections and 4 rooms, 20 wrong codes a minute
refuse an address for a minute.

## Running the relay

```
python3 recomp/relay/d2relay.py --port 4000 --port 443
```

### On Fly.io

From `recomp/relay` (Fly builds the image remotely; no local Docker). `fly.toml` names no app: put your own name in it.

```
flyctl launch --copy-config --no-deploy     # once: creates the app
flyctl deploy --ha=false                    # exactly one machine: rooms live in its memory
flyctl ips allocate-v4                      # once: a dedicated IPv4 (billed monthly); plain TCP needs one
```

Players use `<app>.fly.dev` (port 4000), or `<app>.fly.dev:443` on networks that only let web ports out. Fly's
`proxy_proto` handler gives the relay each player's own address (`--proxy-protocol`).

### On Edgegap

`recomp/relay/edgegap.json` is the app version: TCP 4000 named `gameport`, restart policy never, at most 12 hours. On
Edgegap the relay ignores `--proxy-protocol` (nothing is in front of it), stops its own deployment after
`EDGEGAP_IDLE_MINUTES` (10) with nobody on it, and on SIGTERM tells every connection and exits 0.

- **Registering the version:** add the repository secrets `EDGEGAP_API_TOKEN`, `EDGEGAP_REGISTRY_USERNAME`,
  `EDGEGAP_REGISTRY_TOKEN` and the variable `EDGEGAP_REGISTRY_PROJECT`, then push a tag such as `server-v1`.
- **From a terminal:** `EDGEGAP_API_TOKEN=... ./scripts/edgegap-deploy [--ip <a player's public IP> ...]` waits until
  it is ready and prints `host:port` and the request id; `./scripts/edgegap-stop <request id>` stops it.
- **From the launch window:** Server: Your Edgegap, or Edgegap Lobby.

## Tests

```
cd recomp/relay && python3 -m unittest test_d2relay
cd recomp && cc -O1 -I runtime -I runtime/win32 -o /tmp/relay_harness tests/relay_harness.c runtime/win32/relay.c -pthread
python3 tests/relay_e2e.py /tmp/relay_harness
```
