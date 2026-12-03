# Diablo II online through a relay

The game's own TCP/IP games need the host to take connections on TCP 4000, which means a router forward, a firewall
rule, or both. **Online Server** (the launch window's Multiplayer, Type) plays the same games through a relay instead:
every player's game dials out to it, so nobody opens anything. No relay is built into the app: someone in the group
runs one and everyone pastes its address.

## Pieces

| Piece | Where |
|---|---|
| The relay | `recomp/relay/d2relay.py` (Python standard library only), with its `Dockerfile`, `fly.toml` and `edgegap.json` |
| The game's side | `recomp/runtime/win32/relay.c` (with `d2net.c`'s Join Game list) |
| The launch window's rows | `recomp/host/launcher_relay.m` (included by `launcher.m`; the same file as the Delta Force port's) |
| Running a relay of your own | the **game-servers** repository: this relay with a Fly.io guide and an Edgegap guide |

## Launch window: Multiplayer, Type: Online Server

The launcher holds no account, key or token: it only needs the relay's address. Someone in the group runs a relay
(on Fly.io, Edgegap, or any computer with TCP 4000 open) and everyone pastes its address.

| Row | What it does |
|---|---|
| **Server** | The relay's address: `name.fly.dev` (a bare Fly app name works too), or `host:port` (an Edgegap relay's address always has its port). Press it and paste (⌘V) |
| **Room** | Host a Room, or Join a Room |
| **Room Code** | Host: your code, made for you (press for a new one); tell friends. Join: the host's code |
| **Listing** | Host: **Private** (only friends with the code join) or **Public** (listed under Find a Game for everyone on the same server with the same build of the game) |
| **Room Name** | Host, Public: what Find a Game shows (32 letters at most) |
| **Password** | Host: none, or one friends must type to join. Join: the room's password, for a room that has one (Find a Game asks it; a code typed by hand needs it typed here). Only hashes are kept (in `launcher.plist`) and sent: SHA-256 of `room:` and the password, 16 hex digits; the relay never sees the password |
| **Find a Game** | Join: the server's public rooms (name, players, whether it has a password). Pick one to fill in Room Code; a room with a password asks for it |

In the game: the host picks TCP/IP Game, Host Game. A joiner picks TCP/IP Game, Join Game: the list shows the room
("Online server (relay)"); Join types its address (127.0.0.1) and connects through the relay. A crash report replaces
the relay's address with `(server)`.

## Runtime settings (the launch window sets them)

| Variable | Meaning |
|---|---|
| `D2_RELAY` | The relay, `host[:port]` (port 4000 when none is given) |
| `D2_ROOM` | `host`, or the room code to join |
| `D2_RELAY_CODE` | Host: the room code to ask for (shown in the launch window before the game starts) |
| `D2_RELAY_BUILD` | The first 16 hex digits of `Game.exe`'s SHA-256: the relay keeps different builds apart |
| `D2_RELAY_NAME` | The room's name (what Find a Game shows) |
| `D2_RELAY_PUBLIC` | Set: the room is Public (in the relay's room list) |
| `D2_RELAY_PASS` | The room password's hash (the host's, or the one a joiner typed) |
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
09 ROOMS, 08 ERROR (`wrong password`, `no such room`, `room full`, `room code in use`, `bad room code`, `version: ...`, `too many wrong codes, wait
a minute`, `relay full, try again later`). Room codes are 6 characters from `BCDFGHJKMPQRTVWXY2346789`. Limits: 15
joiners a room, 60 s of silence drops a connection, per address 32 connections and 4 rooms, 20 wrong codes a minute
refuse an address for a minute.

HELLO's text: `D2R1 host <build> <CODE or *> <listing> <name>`, `D2R1 join <CODE> <build> <password hash or ->`, or
`D2R1 list <build>`. `<listing>` is `pub` or `priv`, then `:<password hash>` when the room has one. A list is answered
with one ROOMS frame (the public rooms of that build, a line each: `CODE<TAB>players<TAB>8<TAB>locked 0/1<TAB>name`),
then the relay hangs up.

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

`recomp/relay/edgegap.json` is the app version: TCP 4000 named `gameport`, restart policy never. On Edgegap the relay
ignores `--proxy-protocol` (nothing is in front of it), stops its own deployment after `EDGEGAP_IDLE_MINUTES` (10)
with nobody on it, and on SIGTERM tells every connection and exits 0. Edgegap gives each deployment its own address
and port (`name.pr.edgegap.net:31504`): that is what everyone pastes under Server. The game-servers repository has the
steps (an image built by GitHub Actions in your fork, the app version, starting and stopping a relay).

## Tests

```
cd recomp/relay && python3 -m unittest test_d2relay
cd recomp && cc -O1 -I runtime -I runtime/win32 -o /tmp/relay_harness tests/relay_harness.c runtime/win32/relay.c -pthread
python3 tests/relay_e2e.py /tmp/relay_harness
python3 tests/room_list_e2e.py /tmp/relay_harness --app work/full/app/Diablo2Native --exe work/Game.exe --game <Diablo II folder>
                                                 # Find a Game (the launch window's list) and room passwords
RELAY_E2E_ADDR=host:port python3 tests/relay_e2e.py ...   # either one against a relay already running (on Edgegap, say)
```
