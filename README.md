# Diablo II for Apple Silicon Macs

![Diablo II, native on Apple Silicon](media/hero.jpg)

[![Buy me a Continue on Ko-fi](https://img.shields.io/badge/Buy_me_a_Continue_%7C_%245-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/speakerjosh)

Diablo II and Lord of Destruction (patch 1.14d), statically recompiled from your own copy into native arm64 code and
run on Metal and Core Audio, the way [dungeon-siege-macos](https://github.com/Joshspeakman/dungeon-siege-macos) and
dungeon-siege-2-macos do for the Dungeon Siege games. No Wine, no Rosetta, no emulator.

Nothing from the game is in this repository or in the download: the app is built from your own copy, on your Mac.
There are two ways to get it:

- **Download the app** ([Releases](https://github.com/Joshspeakman/diablo-2-macos/releases)): drag it to
  Applications, open it and drop your Diablo II folder on it. It checks your copy, builds the game in a couple of
  minutes and starts it. No developer tools, no Terminal. See [Install the app](#install-the-app).
- **Build from source** with `./install.sh`: the same game, built by the Xcode command line tools from a clone of this
  repository; this is also how the Nightly app is installed. See [Build from source](#build-from-source).

Either way your game is copied into the app's own folder (from the same disk, an APFS clone that takes almost no
extra space), so the folder you installed from can be deleted afterwards. It is never changed.

## Screenshots

| | |
|---|---|
| ![The launch window](media/screenshots/screenshot-launcher.png) | ![Rogue encampment](media/screenshots/screenshot-01-rogue-encampment.jpg) |
| ![Act 1](media/screenshots/screenshot-02-act-1.jpg) | ![Character select](media/screenshots/screenshot-03-character-select.jpg) |
| ![Inventory](media/screenshots/screenshot-04-inventory.jpg) |  |

## State

**Beta.** [Beta 4](https://github.com/Joshspeakman/diablo-2-macos/releases/tag/beta-4) is the first download you
install by dragging: a ready-made app with its own setup window that builds the game from the folder you drop on it,
and updates itself from this page's releases. It also brings the original Glide / 3dfx renderer on Metal (with an
optional glow), and runtime fixes for multiplayer (connections and sockets) and sound. The game is playable natively:

- the Blizzard intro and the cinematics (Bink, with sound), the title, the menus;
- single player: new characters of every class, all five acts (their towns and waypoints), every class's skills, the
  HUD, dialogue with speech, saving and loading;
- multiplayer without Battle.net: an **online game list** that needs no server (the menus' Battle.net buttons lead
  to it), and the game's own **TCP/IP** games on a LAN, by address (see [Playing online](#playing-online));
- the game's original renderers, including Glide/3dfx on Metal: DirectDraw (the classic 8-bit picture), its windowed mode, and Direct3D with
  both of its views (see [Graphics](#graphics));
- an optional remastered Direct3D picture: drawn at the display's resolution, smooth textures, 60/120 fps or the
  display's refresh rate, widescreen or ultra-wide, and zooming out with the mouse wheel or a trackpad pinch, each a
  switch in the launch window;
- sound through DirectSound on Core Audio: music, effects, speech, and the game's **3D Sound** and **Environmental
  Effects** (see [Sound](#sound)).

Blizzard's Battle.net itself is not available (see [Playing online](#playing-online)). What's next:
[docs/PLAN.md](docs/PLAN.md).

## Requirements

- An Apple Silicon Mac (M1 or later) with macOS 14 or later (built from source, the app also runs on macOS 13).
- About 4 GB free for the app's copy of the game and the built game code (the copy is an APFS clone: on the same disk
  it takes almost no space).
- Only to build from source: the Xcode command line tools (`xcode-select --install`, for `clang`, `python3` and git).
  The first build makes `recomp/.venv` and installs Capstone and Unicorn into it with pip, so it needs the internet
  once. The downloaded app needs none of this: it carries its own compiler.
- Diablo II for **Windows**, updated to **1.14d** (Blizzard's last classic patch). Only that `Game.exe` is accepted
  (SHA-256 `631066c1649c4ea9ffe48bf97e24c00bca1f7a6759c21150f1a79982589adaaf`): any other version is refused.
  Testing used Lord of Destruction. The installer does not require expansion archives, but a base-game-only
  installation has not been verified; the hash check still applies.
- Build time and peak disk use have not been verified for a clean install. Allow room for your game files,
  generated source and object files, the app, and additional update worktrees; time varies with the Mac.

## Getting the game files

What the build needs is the folder a Windows installation of Diablo II 1.14d leaves: `Game.exe`, `D2.LNG`,
`binkw32.dll`, `SmackW32.dll`, `ijl11.dll` and the archives `d2data.mpq`, `d2char.mpq`, `d2sfx.mpq`, `d2music.mpq`,
`d2speech.mpq` and `d2video.mpq`. `install.sh` checks for those files and says which one is missing.
For the tested Lord of Destruction setup, copy the whole patched installation, including all expansion archives;
the installer does not check that those archives are complete.

- **From a Windows PC:** install Diablo II (and Lord of Destruction) from Blizzard's classic download on your
  Battle.net account or from your discs, make sure it is at 1.14d, and copy the whole `Diablo II` folder to the Mac
  (anywhere, e.g. `~/Games/Diablo II`).
- **On the Mac, with Wine or CrossOver:** install the Windows version into a Wine prefix or a CrossOver bottle and
  patch it to 1.14d there. `install.sh` finds it by itself in the usual places (see below). Wine is only needed for
  the installer; the app doesn't use it.
- **Blizzard's Mac version won't do:** the classic Mac client has no `Game.exe`, and this port recompiles the
  Windows program. The search skips it.

Do not assume a fresh Blizzard download is already 1.14d. Blizzard's [classic patch instructions](https://us.forums.blizzard.com/en/blizzard/t/diablo-ii-2000-unable-to-identify-version-2021/17508)
describe downloads that need a separate update. Apply the appropriate Windows patch for your installation before
copying it, then check `Game.exe` against the hash above; the current download's version has not been verified here.

Characters from Windows are `.d2s` files in `Saved Games\Diablo II` (older versions kept them in the game's `save`
folder); see [Where things go](#where-things-go) for where they go here.

## Install the app

1. Download `Diablo-II.dmg` from the newest [release](https://github.com/Joshspeakman/diablo-2-macos/releases), open
   it and drag **Diablo II** to Applications.
2. Open it. The first time, macOS stops it, because the app isn't signed with a paid Apple developer certificate:
   click Done, open System Settings → Privacy & Security, scroll down and click **Open Anyway** next to Diablo II.
   This is needed once.
3. A setup window in the game's look asks for your game. Give it your Diablo II folder (1.14d, see
   [Getting the game files](#getting-the-game-files)) any of three ways:
   - drop the folder onto the window;
   - drop it onto the app's icon (in the Dock or in Applications);
   - or put it in `~/Games/Diablo II/Put Game Files Here` (the window shows that folder) and open the app again.
4. The app checks `Game.exe` and the other files and says what's wrong if anything is (another version, a missing
   archive). Then it copies the game into `~/Games/Diablo II/game-files`, builds the game's code for your Mac with
   the compiler it carries (about 2 minutes on an M1 Pro), and opens the launch window. It offers to move the folder
   you dropped to the Trash; it no longer needs it.

That happens once. Later launches go straight to the launch window. If an update changes the game code, the next
launch rebuilds it the same way, by itself.

| What | Where (downloaded app) |
|---|---|
| The app | `/Applications/Diablo II.app` (or wherever you dragged it) |
| Your game, copied | `~/Games/Diablo II/game-files` |
| The built game code | `~/Games/Diablo II/recomp` |
| Characters | `~/Games/Diablo II/drive_c/Users/player/Saved Games/Diablo II` |
| Settings, log, crash reports | `~/Games/Diablo II` (`registry.txt`, `launcher.plist`, `Diablo2Native.log`, `CrashReports`) |

Characters from an app built from source (or from Windows) are `.d2s` files: copy them into the Characters folder above.

## Build from source

Keep the clone in a path without spaces: the current compile scripts split source paths on whitespace.

```sh
git clone https://github.com/Joshspeakman/diablo-2-macos.git
cd diablo-2-macos
./install.sh                                    # finds the game in the usual places
./install.sh --game-dir "/path/to/Diablo II"    # or names the folder (the one with Game.exe and the .mpq archives)
```

This checks `Game.exe` (1.14d) and the other files, copies the game into the data folder (`game-files`; `--in-place`
reads your folder instead), recompiles the game with its Bink, Smacker and JPEG libraries and installs **Diablo II
Native** in `~/Applications`. Open it from there (Finder, Launchpad or
Spotlight shows it as "Diablo II").

| Option | What it does |
|---|---|
| `--game-dir DIR` | The Diablo II folder. Without it, the folder an app installed earlier was set up with is used again; failing that, the first folder with the right `Game.exe` among `~/Games/*/prefix/drive_c/Program Files*/Diablo II*`, `~/Games/*/drive_c/Program Files*/Diablo II*`, CrossOver bottles (`~/Library/Application Support/CrossOver/Bottles/*/drive_c/Program Files*/Diablo II*`), `~/.wine/drive_c/Program Files*/Diablo II*`, `/Applications/Diablo II*` and `~/Games/Diablo II*` |
| `--app-dir DIR` | Where the app goes (default `~/Applications`) |
| `--data-dir DIR` | Where settings, characters, logs and the copy of the game go (default `~/Games/Diablo2Native`) |
| `--in-place` | Read the game from the folder you name instead of copying it into the data folder (that folder then has to stay) |
| `--nightly` | Installs **Diablo II Nightly** next to the stable app: the `nightly` branch, fetched from GitHub into `build/nightly` (this checkout is left as it is) and built from there. It shares the data folder with the stable app. Run it again to update it |

Running `./install.sh` again rebuilds and reinstalls the app; the data folder is kept.

The app's icon and the launch window's art (the main menu's backdrop and the flaming logo) are decoded from your own
archives at install time (`recomp/tools/d2art.py`, `recomp/tools/d2_icon.m`).

## Where things go

For the downloaded app, see [Install the app](#install-the-app). An app built from source:

| What | Where |
|---|---|
| The app | `~/Applications/Diablo II Native.app` (and `Diablo II Nightly.app`) |
| The game's data | `~/Games/Diablo2Native/game-files`, the copy made at install (or your own folder with `--in-place`), never written to |
| Characters | `~/Games/Diablo2Native/drive_c/Users/player/Saved Games/Diablo II`, where 1.14d keeps them on Windows. Copy `.d2s` files there to bring characters over |
| The game's own settings (what it keeps in the registry on Windows) | `~/Games/Diablo2Native/registry.txt` |
| The launch window's settings | `~/Games/Diablo2Native/launcher.plist` |
| Log | `~/Games/Diablo2Native/Diablo2Native.log` (Nightly: `Diablo2Nightly.log`); at the next launch after it exceeds 5 MB, the previous log is kept as `.old.log` |
| Update output | `~/Games/Diablo2Native/update.log` |
| Crash and hang reports | `~/Games/Diablo2Native/CrashReports` |
| Build files | in the clone: `recomp/work` (the generated code), `recomp/.venv` (the recompiler's Python tools), `build/` (the updater's and `--nightly`'s checkouts) |

The app itself contains a copy of your `Game.exe` (`Contents/Resources/Game.exe`) and the code recompiled from it, so
it is a build of your copy for your Mac.

[Game Mode](https://support.apple.com/en-us/105118) requires macOS 14 or later and macOS full screen. The game uses that
full-screen mode; Notch → Around the Notch uses a borderless window over the whole display without Game Mode
instead (macOS full screen always keeps a picture below the camera).

## The launch window

The app opens with a launch window in the game's own look. **Play** starts the game; the buttons open each group of
settings. They are kept in `launcher.plist` and apply at the next Play. Defaults are in bold; a new install starts
with the remastered Direct3D picture, and the original look is a few switches away (see [Graphics](#graphics)).

| Setting | Choices |
|---|---|
| Video | Glide / 3dfx (the original Glide renderer on Metal) · DirectDraw (the classic renderer, 800×600) · **Direct3D** (the game's 3D renderer, with the options below; plays the cinematics too) · Windowed Mode (the game's `-w` renderer; no cinematics) |
| 3D graphics → View | Game's Choice (the game's Options → Video → Perspective, as it last saved it) · Isometric · **Perspective** |
| 3D graphics → Resolution | Original (800×600, scaled to the display like DirectDraw) · **Display** (the game's frame drawn at the display's resolution: crisp edges and text) |
| 3D graphics → Textures | Sharp (the original pixels) · **Smooth** (bilinear filtering; cut-out sprites keep clean edges) |
| 3D graphics → Frame Rate | Original (25, as the game draws) · 60 · 120 · **Display** (its refresh rate): movement blended between the game's ticks |
| 3D graphics → Width | Original (4:3) · **Display** (the display's shape at the same height: more of the world to the sides; others in multiplayer see less) |
| 3D graphics → Zoom | Off (the game's own view) · Wheel or Pinch, 1.5× · **Wheel or Pinch, 2×** (wheel down or pinch to see more of the world, wheel up or spread the fingers to come back) |
| Display → Scaling | **Sharp** (square pixels, smoothed only at their edges) · Smooth (bilinear) · Pixel (nearest) · CRT (sharp with scanlines) |
| Display → Glide Glow | **Off** (original lighting) · Subtle · Strong: optional colored bloom around bright world details, only with Glide / 3dfx |
| Display → Notch (only on a display with a notch) | **Hide the Notch** (the picture below the camera, in macOS full screen) · Around the Notch (the whole display, the camera over the picture's top centre) |
| Multiplayer → Type | **Internet (Game List)** (the Battle.net buttons lead to the online game list) · LAN (Classic) (the game's own TCP/IP, as it was: type the host's address) · Online Server (through a relay on Fly.io or Edgegap: no ports to open; its rows below) |
| Multiplayer → Server, Room, Room Code, Listing, Room Name, Password, Find a Game | Online Server only: the relay's address (paste it), host or join, the room code; a host's room Private or Public (listed under Find a Game), its name and an optional password; a joiner's Find a Game lists the server's public rooms ([docs/D2-RELAY.md](docs/D2-RELAY.md)) |
| Multiplayer → Group | **Public** (anyone with this port sees your hosted games) · Private: *name* (press to set a group name: only copies with the same name see each other's games) |
| Multiplayer → Router | **Open Port When Hosting** (asks your router, by UPnP or NAT-PMP, for TCP and UDP 4000 while you host) · Leave Router Alone (forward them yourself) |
| Updates | the downloaded app: whether a newer release is out, and pressing it installs that release; an app built from source: whether a newer commit of its branch is on GitHub, and pressing it rebuilds the app from it (see [Updating](#updating)) |

The 3D graphics settings apply to both Direct3D and Glide / 3dfx. The game's own options (gamma, contrast, sound and music
volume, light quality, ...) are in its Options menu and are kept between sessions.

Glide Glow runs after the world is drawn and before the interface and gamma correction. It spreads bright scene colors into a small surrounding halo; distant dark areas and the HUD retain their original appearance. It is an optional bloom effect, not new dynamic lights or shadows. Off performs no glow passes. Direct3D, DirectDraw, menus and cinematics do not receive this effect.

## Graphics

Diablo II has two looks, and both are here:

- **Isometric** ("2D"): the classic flat view. DirectDraw always shows it; Direct3D shows it with View → Isometric.
- **Perspective** ("3D"): the game's Direct3D mode tilts the ground away toward the horizon, with depth as you walk.
  3D graphics → View → Perspective (or the game's own Options → Video → Perspective).

The launch window's **3D graphics** group offers both original and modern display settings. Its defaults are Display
resolution, Smooth textures, Display frame rate and width, and zoom up to 2×. For the original presentation, select
Original resolution/frame rate/width, Sharp textures, and Zoom Off:

| Option | What it does |
|---|---|
| Resolution → Display | The game's triangles are drawn at the display's resolution rather than as an 800×600 picture scaled up: crisp edges, text and detail |
| Textures → Smooth | Filtered textures (no stair-steps); sprites keep clean edges |
| Frame Rate → 60 · 120 · Display | Frames between the game's 25 ticks a second, with movement blended between them: smooth walking, scrolling, monsters and missiles |
| Width → Display | The display's shape (16:10, 16:9, 21:9, ...): more of the world to the sides, the interface at the screen's edges, menus kept 4:3 in the middle |
| Zoom → Wheel or Pinch | Zoom out with the mouse wheel (on a trackpad: scroll with two fingers, or pinch) to see more of the world around you, up to 1.5× or 2×; wheel up (or spreading the fingers) returns to the game's own view. The interface stays as it is |

A "remastered" setup: Video Direct3D, View Perspective (or Isometric), Resolution Display, Textures Smooth, Frame Rate
Display, Width Display, Zoom Wheel or Pinch.

Known limitations: with more frames, the picture runs up to one tick (40 ms) behind the game and character
animations stay at 25 frames a second; in Width → Display the help screen (H) still points at its 800×600 places, and
in multiplayer a wider or zoomed-out view shows more than other players see. Zoomed out, the GPU draws that much more
of the world (about 2.5× at 1.6×, so at the display's resolution the frame rate can halve), and at the farthest zoom in
a large outdoor area the ground can end at the rooms the game has loaded around you.

## Sound

The game's Options → Sound Options has two settings that a 2000s sound card unlocked, and both work here:

- **3D Sound**: each effect is a positioned voice (DirectSound 3D): placed left or right of your character as on screen
  and faded with distance. 3D Bias (the slider under it) then becomes available too.
- **Environmental Effects**: the room's acoustics, as Creative's EAX 2.0 cards gave them. Every area has its own
  environment in the game's data (`SoundEnviron.txt`): none in the towns, a faint wide space in the wilderness, a stone
  room's reverb in caves and the Catacombs, a hall in the Monastery, long tails in the tombs. A reverb in the runtime
  (`recomp/runtime/win32/eax_reverb.c`: early reflections and an 8-line feedback delay network) renders them from
  those numbers: decay time, high-frequency decay, reflections and reverb levels and delays, room size, diffusion.
  Each sound's own EAX settings (direct and room levels, obstruction, occlusion) are applied as well.

Both are off until chosen, and the game remembers the choice.

## Playing online

Blizzard's Battle.net servers won't take this copy, so the port never contacts them: the menus' **Battle.net**
button (and **Open Battle.net** under Other Multiplayer) leads to the game's own TCP/IP screen instead, and reads
**ONLINE GAMES** (or **LAN GAMES**). The gateway line under it is hidden. Connections to Blizzard's addresses that
the game has built in (207.82.87.x, ports 6112–6113) are refused (`recomp/runtime/win32/winsock.c`). The TCP/IP
screen's Cancel returns to the main menu.

The launch window's **Multiplayer → Type** picks how games are found:

- **Internet (Game List)**, the default. A game you host (TCP/IP screen → Host Game) is listed without any server:
  it is announced on BitTorrent's public DHT, the same way the Delta Force port's NovaWorld list works, and answers
  the list's questions on UDP 4000 with the host's character, class, level, difficulty and number of players.
  **Join Game** opens the game's address box with the list over it; it asks the hosts the DHT knows, the local
  network and this Mac every second. Pick a game and its address is typed into the box and confirmed, as a player
  would. The TCP/IP screen's "Your IP Address" shows your public address (your router's), which is what other
  players need.
- **Online Server**: the same games through a relay, so nobody forwards a port or opens a firewall. No relay is built
  in and the launcher holds no account or key: someone in the group runs a relay (the **game-servers** repository has
  it, with guides for Fly.io and Edgegap) and everyone pastes its address under **Server**. **Room**: host, and tell
  friends the **Room Code** (or make the room **Public** so it shows under **Find a Game**, with a **Password** if you
  like), or join with the host's code or from Find a Game. In the game, Host Game as usual; Join Game lists the room.
  Everything else: [docs/D2-RELAY.md](docs/D2-RELAY.md).
- **LAN (Classic)**: the game's own TCP/IP, as it was. Host Game on one Mac; on the others Join Game and type the
  host's address (its TCP/IP screen shows it). Nothing of the list runs: no DHT, no router, nothing listening on
  UDP 4000.

**Group** makes a private list: only copies with the same group name (like a shared password) find each other's
games; it is part of the list's key, and hosts answer only questions that carry it. **Router**: with Open Port When
Hosting, a host asks the router (UPnP or NAT-PMP) to forward **TCP 4000** (the game) and **UDP 4000** (the list)
while it hosts; the forward is removed when hosting stops, and one left behind by a crash is removed at the next
start. If your router doesn't do UPnP or NAT-PMP, forward both ports to the hosting Mac yourself and choose Leave
Router Alone.

The first time, macOS asks whether the app may find devices on your local network: allow it for LAN games (System
Settings → Privacy & Security → Local Network, if you said no). If the macOS firewall is on, allow the app to accept
incoming connections when you host.

The game list is this port's own: it lists games hosted by this port. While you host on the public list, your public
address is visible to anyone who looks.

## Controls

The game's own: the mouse (left button to move and attack, right button for the right-hand skill) and its keys, as
on Windows; change them in the game's Options → Configure Controls. On the Mac:

- On a trackpad, a click is the left button and a two-finger click the right one (macOS's secondary click).
- With 3D graphics → Zoom on, the mouse wheel (or two-finger scrolling) and a trackpad pinch zoom out and back in.
- Esc goes to the game (it doesn't leave full screen); keys with ⌘ go to macOS, so ⌘-Tab switches apps.

## Updating

**The downloaded app** updates from this page's releases: its launch window's **Updates** row shows when a newer
release (betas included) is out, and pressing it downloads that release and swaps it in. Your game copy, characters and
settings are kept; if the new release changes the game code, the next launch rebuilds it from your copy. If the app
sits somewhere it can't write to, download the new release and drag it in instead.

**An app built from source:** the launch window's **Updates** row asks GitHub, each time it opens, whether the branch the app follows has a different
commit from the one it was built from: **Diablo II Native** follows `main`, **Diablo II Nightly** follows `nightly`.
Press it to update: the branch is fetched into a worktree of the clone you installed from (`build/stable` or
`build/nightly`), the app is rebuilt from your own copy of the game, and a Restart button appears when it finishes. Your
characters and settings are kept. A failed update changes nothing if it stopped before installing; the details are
in `~/Games/Diablo2Native/update.log`.

- `main` is the stable line; `nightly` has the newest, experimental work. Both apps can be installed side by side and share characters and settings.
- Keep the clone where it was when you installed: the updater runs in it. An app installed from a folder that isn't a
  git clone of this repository shows "Not available". It never asks for a password: "Couldn't check" means GitHub
  wasn't reachable (or git couldn't fetch without asking).
- From the terminal instead: `git pull` in the clone and `./install.sh` (it reuses the game folder of the app
  already installed), or `./install.sh --nightly` for the Nightly app.

**Custom folders:** if you installed with `--app-dir` or `--data-dir`, update by hand with the same options.
The Updates button does not preserve them: it can install into the default app folder or switch to the default data
folder. Your existing characters remain in the original data folder.

The update check compares commit IDs, without checking ancestry. An app built from a local commit ahead of its
remote branch can therefore be offered an older commit; update that build by hand.

## Uninstalling

The downloaded app: move `Diablo II.app` to the Trash, and `~/Games/Diablo II` too if you don't want your characters
(copy `drive_c/Users/player/Saved Games/Diablo II` somewhere first) and the game copy any more.

Built from source:

```sh
rm -rf ~/Applications/"Diablo II Native.app" ~/Applications/"Diablo II Nightly.app"
rm -rf ~/Games/Diablo2Native        # your characters and settings: copy Saved Games/Diablo II somewhere first
rm -rf /path/to/diablo-2-macos      # the clone, with its build files (recomp/work, recomp/.venv, build/)
```

Your Diablo II folder was never changed.

## Known issues

- Battle.net itself isn't available: its buttons lead to the game list instead.
- Online games through the game list have been tested with a host and a player on the same Mac; not yet between two
  networks, or with more than two players.
- With more frames per second, the picture runs up to one tick (40 ms) behind the game, and character animations
  stay at 25 frames a second.
- With Width → Display, the help screen (H) still points at its 800×600 places; in multiplayer a wider or zoomed-out
  view shows more than other players see.
- Zoomed out, the GPU draws that much more of the world (about 2.5× at 1.6×): at the display's resolution the frame
  rate can halve. At the farthest zoom in a large outdoor area, the ground can end at the rooms the game has loaded
  around you (black patches at the far corners).
- Windowed Mode doesn't play the cinematics; DirectDraw, Direct3D and Glide do.
- Deeper play (bosses, the cube, trading, mercenaries) can reach code that hasn't run yet; the crash report names
  what was missing.
- The October 2026 comparison against the original 1.14d picture is tracked in
  [issue 1](https://github.com/Joshspeakman/diablo-2-macos/issues/1).

## Troubleshooting

| Message or symptom | What to do |
|---|---|
| macOS says the app "can't be opened" or "is damaged" | It's unsigned: use System Settings → Privacy & Security → Open Anyway (see [Install the app](#install-the-app)). If it says damaged, the download was cut short: download it again |
| The setup window says the folder isn't Diablo II 1.14d, or names a missing file | Drop the folder that holds `Game.exe` and the `.mpq` archives, updated to 1.14d |
| `... is not Diablo II 1.14d` | Update the game to 1.14d (Blizzard's last classic patch) first. Only the original 1.14d `Game.exe` is accepted; modified executables, older patches and the Mac client are refused |
| `the game folder has no ...` | Point `--game-dir` at a complete installation (see [Getting the game files](#getting-the-game-files)) |
| `usage: install.sh --game-dir ...` | No installation was found in the usual places: name the folder with `--game-dir` |
| `clang is missing` / `python3 is missing` | Install the Xcode command line tools: `xcode-select --install` |
| `the native build is for Apple Silicon Macs` | This port needs an M-series Mac |
| The launch window shows a plain title | Its art couldn't be read from your archives; the game itself is unaffected |
| "Diablo II stopped unexpectedly" | A report was written to `~/Games/Diablo2Native/CrashReports` (Show Report opens it). A hang you had to force-quit is reported the next time the app opens. Please attach the report and the log (`Diablo2Native.log`) to a [GitHub issue](https://github.com/Joshspeakman/diablo-2-macos/issues) |
| Nobody sees your hosted game | Check Multiplayer → Type is Internet on both sides, and the same Group; let the router forward TCP and UDP 4000 (or forward them yourself); allow the app through the macOS firewall |
| A LAN join doesn't connect | Allow Local Network access (System Settings → Privacy & Security → Local Network) and check the address on the host's TCP/IP screen |
| Updates says "Couldn't check" | GitHub wasn't reachable, or git couldn't fetch the clone's `origin` without a password; press it to retry |

## Tests

```sh
recomp/tests/run_tests.sh                        # no game files needed: renderer, launch window, reverb, game list
recomp/tests/run_tests.sh "/path/to/Diablo II"   # and the game end to end (after ./install.sh or recomp/build.sh)
```

- **Present shader** (`present_shader_test.m`): the Metal renderer draws a known picture into an offscreen drawable;
  every pixel is checked for each scaling filter (whole-pixel blocks, blends only at block edges, bilinear, scanline
  shading) and for the gamma ramp.
- **Glide** (`glide_metal_test.m`): the guest Glide ABI through Metal, including palette changes, chroma key, separate color/alpha blending, clipping, display scaling, framebuffer movie transfers and reopening at a new size.
- **Glide glow** (`glide_glow_test.m`): localized colored bloom, unchanged distant darkness and interface, strength choices, 1×/2× render scaling, gamma applied once, and isolation from other renderers. For gameplay comparisons, `DS_SHOT_PRESENTED=1` includes the final display-pass gamma in development screenshots; the default captures the raw framebuffer.
- **Launch window** (`launcher_test.m`): its settings reach the runtime and are remembered; it draws with the art.
- **EAX reverb** (`eax_reverb_test.c`): measured from impulse responses: the decay time (0.8–5 s, ±20%), the faster
  treble decay with a low decay HF ratio, nothing before the reflections delay, levels in millibels (−600 mB = −6 dB of
  energy; the late reverb's whole energy equals its level within 1.5 dB from a 2 m room to a 100 m space), silence when
  the room is off, decorrelated stereo.
- **Renderer bounds, frame trace, critical sections** (`renderer_init_test.m`, `renderer_ring_test.m`,
  `frame_trace_test.c`, `critical_sections_test.c`, under the address and undefined-behaviour sanitizers): see
  [recomp/README.md](recomp/README.md#validation).
- **Game list** (`d2net_test.c`, `p2p_dht_test.c`, `p2p_dht_fuzz.c`): the list's questions and answers, groups,
  malformed and oversized questions and the rate limit; the DHT client against fake nodes, and fuzzed with damaged
  answers. No internet, no router.
- **The game** (`game_test.py`), on your copy in a scratch folder, through the window's own input path:
  - *video*: the Bink intro is shown (640×480 16-bit pictures that move) with its sound;
  - *menus, ingame, gdi*: every 8-bit picture on screen is exactly the game's palette for that frame (no colour lost
    between the game's pixels and the screen), in both renderers; the life and mana orbs are drawn in Act 1;
  - *speech*: talking to Warriv plays his introduction, and the recorded output matches the same speech decoded
    independently from `d2speech.mpq` (`tools/mpq.py`: Huffman + ADPCM + implode) with correlation ≥ 0.8 (0.95–0.97
    measured) at the same offset in several windows (right speed, no drift);
  - *walk, save, load*: a click moves the character; Save and Exit writes a valid `.d2s`; Single Player lists it and
    loads it back into the game;
  - *d3d*: the Direct3D renderer: a new character is made and saved, then loaded in the Isometric and the Perspective
    view; the HUD is drawn in each, the game keeps the view chosen, and the same place looks different in the two;
  - *d3d-hd*: the same character at the display's resolution with smooth textures: a larger 4:3 frame, the HUD in
    its place, the same brightness as at 800×600;
  - *d3d-fps*: the same character walking at 60 and 120 frames a second: 12 consecutive frames read back from the GPU
    shortly after loading, each moved on from the one before by an even step (blended, not repeated);
  - *zoom*: Direct3D with Zoom 2×: ten wheel notches out draw the world to the screen's corners with the bottom bar
    and orbs as they were, and ten back return to the game's own view;
  - *d3d-wide*: the same character 1400 wide: the menus in the middle with black bars at the sides; in game a
    1400×600 frame with the orbs at its edges and the inventory opening at the right edge (not at its 800×600 place);
  - *sound3d*: with 3D Sound and Environmental Effects chosen, the game finds the 3D voices and EAX 2.0 at start,
    plays its effects through 3D buffers it places, sets each one's EAX properties and the area's environment, and
    the mix in the game stays below full scale;
  - *tcpip*: LAN (Classic): two instances, one hosting and one joining by this Mac's LAN address, both in Act 1;
  - *tcpexit*: a host quits through the game's menus with a client still connected, and exits cleanly
    ([issue 2](https://github.com/Joshspeakman/diablo-2-macos/issues/2));
  - *gamelist*: Internet: a host and a joiner through ONLINE GAMES, the joiner picking the host from the game list
    (found on this Mac: the tests never use the public DHT or the router), both in Act 1.
- **Coverage** (`coverage_test.py`, about an hour; run it on its own): a character of every class is made through the
  menus, given every class skill (`tests/d2s.py` edits these scratch characters only), leaves town by its waypoint and
  casts each of its 30 skills, chosen through the game's own skill list in memory; then each act's town is loaded and
  left by its waypoint (found among the map's presets) to the act's first destination, casting there; last, the
  inventory, character, skill tree, quest log, automap and help are opened by their keys in the field. The game must
  keep running and each chosen skill must be the one selected.

  ```sh
  python3 recomp/tests/coverage_test.py --game "/path/to/Diablo II"     # --classes Sorceress,Druid --acts 2,5 for a part
  ```

## Crash log

The launch window's **Crash Log** setting ("Keep a crash log") is on unless you turn it off. When the game stops
unexpectedly, a short log is saved in the data folder's `crash-logs` folder (the newest 20 are kept) and shown to you,
with Copy, Show the file and **Send report…**. It holds the game and its build, how it ended, where it stopped, your
macOS version and Mac model, the display options and the end of the session log. Nothing personal is collected: the
home folder, account and computer names, drive names and network addresses are removed, and no files or game media are
included. Nothing is sent on its own: Send report opens a GitHub issue page with the text filled in, which you read and
submit yourself (it needs a GitHub account). With the setting off, crashes are handled as before.

## How it works

`recomp/build.sh <Game.exe>` analyses the executable (`tools/analyze.py`: 18,414 functions, 95.6% of `.text`),
lifts every function to C (`tools/lift.py`: x86 to C with lazy flags, x87, SEH), does the same for `binkw32.dll`,
`SmackW32.dll` (moved off Bink's address by `tools/rebase_pe.py`) and `ijl11.dll`, and compiles it all for arm64
(about 20,000 functions). The runtime (`recomp/runtime/win32`) is a macOS implementation of the Windows APIs the game
uses (615 functions: kernel32, user32, gdi32, advapi32, DirectDraw, DirectSound, Winsock, ...), and the host
(`recomp/host`) runs the window, input, the launch window and the Metal renderer (`src/renderer`).

Notes on Diablo II:

- 1.14d always runs Direct3D when not windowed. A start-up hook (`tools/lift.py` HOOKS, `runtime/win32/hooks.c`) picks
  among the game's own renderers instead (`D2_RENDERER`): its DirectDraw renderer (default), its windowed GDI mode, or
  its Direct3D renderer, or Glide / 3dfx (`glide`). The first two draw 8-bit pictures in software; `runtime/win32/ddraw_pal.c` (palettized
  DirectDraw 1-7) and the DIB sections in `gdi32.c` turn them into BGRA pictures for the renderer.
- Glide / 3dfx uses the game's original Glide renderer and a native `glide3x` API (`runtime/win32/glide3x.c`). Texture formats, palettes, chroma key, color/alpha combiners, blending, clipping and framebuffer transfers become Metal commands and shaders. It implements the single-texture-unit subset this game uses; it is not a general 3dfx emulator.
- Optional Glide bloom (`D2_GLIDE_GLOW=subtle|strong`, absent/off by default) uses the existing world-pass hooks, with a rectangle captured before zoom alters the view. A `DSR_GLIDE_GLOW` command extracts highlights, blurs them in two half-game-resolution targets, and composites them before the HUD. Target resolution and halo size are independent of Retina scaling. The screen blend bounds highlight brightness; no depth-based lighting or emissive-material metadata is inferred.
- The Direct3D renderer is DirectX 6 (`IDirectDraw4` with `IDirect3D3`, `IDirect3DDevice3`, viewports, textures,
  vertex buffers). The game projects the scene itself, isometric or in perspective, and draws pre-transformed textured
  triangles; `ddraw_pal.c` turns its textures (16-bit, colour keys) into GPU textures and its draws, states and
  DirectX 5-style texture blending into the Metal renderer's commands. The view is the game's `Perspective` registry
  value, which the launch window can set at each start (`D2_PERSPECTIVE=on|off`).
- Display resolution (`D2_RESOLUTION=display`) uses the renderer's render scale (`DSR_RENDER_SCALE`): screen-sized
  targets are made that much larger and the game's screen-space triangles are rasterised into them, so geometry,
  text and texture detail are drawn at the display's pixels rather than scaled up afterwards. With sharp textures the
  scale is a whole number (each texel an even block; the present filter covers the rest), with smooth ones the
  display's exact size. Smooth textures (`D2_TEXTURES=smooth`) force bilinear filtering; transparent texels take
  their visible neighbours' colour and cut-outs are tested at half alpha, so sprites get no dark fringe.
- Frame rate (`D2_FPS`, `runtime/win32/d2smooth.c`): the game moves its units once a tick (40 ms) and in single player
  draws once a tick. Hooks in its frame function (`0x44efa0`) let it draw whenever a frame is due (paced there, so
  ticks are never held back), and around each draw set the moving units' paths (players, monsters, missiles) to
  positions blended between their last two ticks, putting the real ones back afterwards: only the picture sees them,
  and the camera follows the player's drawn position. Animation frames stay at 25 a second. The picture runs up to one
  tick (40 ms) behind the game, the cost of blending between known positions rather than guessing ahead.
- Width (`D2_WIDTH`, `runtime/win32/d2wide.c`): 1.14d already half-supports other widths (an unused 1344×700 mode;
  its bottom bar, orbs and right-hand panels' backgrounds follow the screen's width). The 800×600 mode reports the
  wider size to the game's graphics layer, its renderers and the client (hooks at `0x4f55aa`, `0x509c3f`,
  `0x51126f`, `0x6b5037`, `0x6c7b75`, `0x44ba50`, and the display mode). The rest is placed: the Inventory table's
  right-hand rows (panel, grid, equipment slots) and the Belts table's boxes move out once, so pictures, items and
  clicks agree; the right-hand panels' frame is drawn out by the extra width (a marked stretch of code); the 46
  places that take a side panel as a quarter of the screen get 200 (half its 400 pixels), so the view slides and
  the world ends where the panel does; the world is still drawn between two open panels; out of a game the menus are
  drawn in the middle and the cursor kept to their 800 pixels.
- Zoom (`D2_ZOOM_MAX`, `runtime/win32/d2zoom.c`): the in-game draw (`0x44c990`) draws the world, then the interface.
  For the world pass only, the view's rectangle, the rectangle its ground tiles are tested against and the screen's
  size where the game reads it (graphics layer and client) are made zoom times larger, and the rooms whose ground is
  drawn grow from the player's room and its neighbours to their neighbours too; the Direct3D draws made then are scaled
  back into the screen (`ddraw_pal.c`), and everything is put back before the interface. The camera the pass leaves is
  the larger view's, so input follows: a click in the world (`0x462d00`) and the search for the unit under the cursor
  (`0x467130`) take the point under the cursor in the larger view; the side panel and bottom bar tests keep the screen's.
  The mouse wheel sets a target the view eases to.
- Sound (`runtime/win32/dsound.c`): at start the game probes the sound device for 3D and EAX and greys the options it
  can't have. The device reports hardware 3D voices (the game wants 16), its 3D buffers answer `IKsPropertySet` with
  EAX 2.0 listener and buffer properties (and EAX 1.0 reverb), and those are rendered: 3D buffers placed against the
  listener, each sound's EAX direct/room/obstruction/occlusion levels as gains and treble filters, and its room send
  into the reverb (`eax_reverb.c`), whose settings follow the listener's environment.
- The game's language file `D2.LNG` is loaded as a resource-only module; characters are kept where 1.14d keeps them on
  Windows (`SHGetKnownFolderPath` Saved Games); settings the game keeps in the registry persist in
  `<data>/registry.txt`.
- Online games (`runtime/win32/d2bnet.c`, `d2net.c`, `p2p_dht.c`, `portmap.c`; the research in
  [docs/RE-BNET.md](docs/RE-BNET.md)): the front end's screens are built from one table of controls, and at start the
  Battle.net, gateway and Open Battle.net entries get the TCP/IP Game button's callback, so no Battle.net connection
  is ever started from the menus; the two labels are replaced through the string lookup (`0x524a30`). A hook where
  the Join Game box is built shows the host app's list and fills the box; while the game listens on TCP 4000 it is
  announced on the DHT, and UDP 4000 answers the list's fixed-size questions with details read from the game's
  memory (the front end's game record and the roster).
- WS2_32's ordinals 10–12 differ from WSOCK32's (ioctlsocket, inet_addr, inet_ntoa); the host's own client in a TCP/IP
  game reaches the game's server through loopback.

## Other commands

```sh
recomp/build.sh "/path/to/Diablo II/Game.exe"        # recompile (recomp/work; never committed)
recomp/tools/build_app.sh recomp/work/full           # link the app executable
recomp/run.sh "/path/to/Diablo II"                    # play from the build (data in ~/Games/Diablo2Native)
```

Environment for development:

- the launch window's settings: `D2_RENDERER=ddraw|gdi|d3d`, `D2_PERSPECTIVE=on|off`, `D2_RESOLUTION=original|display`,
  `D2_TEXTURES=sharp|smooth`, `D2_FPS=<n>|display`, `D2_WIDTH=<n>|display`, `D2_ZOOM_MAX=<1-3>` (`D2_ZOOM=<z>`: a fixed
  zoom, for tests), `DSR_FILTER=sharp|smooth|pixel|crt`,
  `DS_NOTCH=hide|around`, `D2_MULTIPLAYER=internet|lan`, `D2_P2P_GROUP=<name>`, `DS_NO_PORTMAP=1` (the router left
  alone);
- online games: `D2_NO_P2P=1` (the game list on the local network only, no DHT), `D2_BNET=1` (the Battle.net buttons as
  they were), `D2_JOIN_ADDR=<address>` (put into the Join Game box), `P2P_DHT_LOG=1` (the DHT lookups);
- testing: `DS_TEST=1` (background window, no launch window), `DS_CMDFILE=<file>` (scripted clicks, keys, typing and
  screenshots), `W32_BURST_DIR=<dir>` (12 consecutive frames when `<dir>/go` appears), `W32_AUDIO_DUMP=<file.wav>`,
  `DSR_RENDER_SCALE=<1-4>`;
- logs: `W32_DDLOG=1`, `W32_REGLOG=1`, `W32_NETLOG=1`, `W32_SEHLOG=1`, `W32_TRACE=<file>`, `W32_DSLOG=1` (DirectSound,
  with every EAX property set), `W32_DS3DLOG=1` (3D placements and their gains), `W32_EAXLOG=1` (each second: what is
  sent to the room and what the reverb adds), `DS_WINLOG=1` (the game
  window: shown and hidden, full screen, activation, and whether it is really on screen);
- the launch window: `DS_LAUNCHER_AUTOPLAY=1` presses Play (tests); Play starts the game in a fresh process (a game
  window shown by the process that ran the launch window could stay off screen in full screen), `DS_SAME_PROCESS=1`
  keeps it in the same one.

## Documentation

- [docs/PLAN.md](docs/PLAN.md): the port's plan and status, the frame-rate and ultra-wide research, what's next.
- [docs/RE-BNET.md](docs/RE-BNET.md): how the Battle.net buttons, the Join Game box and the host's game details were
  found in 1.14d, and the design of the game list.
- [recomp/README.md](recomp/README.md): building by hand, rendering and timing, validation.
- [NOTICE.md](NOTICE.md): notices and credits.

## A note from the author

These projects are roughly 90% built with AI, with human testing along the way. I started them because some of my
favorite games either ran badly on macOS or wouldn’t run at all, and Wine and CrossOver didn’t always get me where I
wanted.

I’m a 40-year-old dad with a full-time job. I don’t have the time or desire to write all of this from scratch, and AI
made it possible to get somewhere with it.

If that puts you off, no hard feelings. Use them, skip them, fork them. It’s all good. I would have happily used an
existing, human-written native port, but I couldn’t find one that did what I wanted. Mostly, I just want to play my
games.

The aim is straightforward native builds without unwanted extras or a stack of translation layers. Forks and
improvements are welcome.

## Legal

Diablo, Diablo II and Lord of Destruction are trademarks of Blizzard Entertainment. This project is not affiliated
with or endorsed by Blizzard. It contains no part of the game: you need your own copy, the build reads it from your
disk and everything generated from it stays on your Mac (in the clone's `recomp/work` and in the app). Details and
credits: [NOTICE.md](NOTICE.md).

## License

The code in this repository is under the MIT License: [LICENSE](LICENSE). The downloaded app carries the license of
everything in it: Diablo II menu > **Licenses...** opens the folder.

## Insert Coin

If this got an old favorite running again, you can buy me a Continue on Ko-fi. It's $5 and it keeps me bringing more of them back.

[![Buy me a Continue on Ko-fi](https://img.shields.io/badge/Buy_me_a_Continue_%7C_%245-FF5E5B?style=for-the-badge&logo=ko-fi&logoColor=white)](https://ko-fi.com/speakerjosh)
