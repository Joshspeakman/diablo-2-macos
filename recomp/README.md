# Recompiler: Diablo II as native arm64 code

This builds the user's own **Diablo II: Lord of Destruction 1.14d** `Game.exe` and its Bink, Smacker and Intel JPEG
DLLs into native Apple Silicon code. Generated game code stays in the ignored `work/` directory. Installation,
graphics options and detailed tests are described in the [main README](../README.md).

```sh
recomp/build.sh "/path/to/Diablo II/Game.exe"
recomp/tools/build_app.sh recomp/work/full
recomp/run.sh "/path/to/Diablo II"
```

After changes confined to the Win32 runtime or host, reuse the existing lifted objects:

```sh
recomp/tools/build_runtime.sh recomp/work/full
recomp/tools/build_app.sh recomp/work/full
```

Changes to the lifter, its hooks, or the input binaries require the full build. `build_runtime.sh` alone does not
refresh lifted game code.

## Rendering and timing

DirectDraw and windowed GDI use the game's 8-bit software renderer. `runtime/win32/ddraw_pal.c` expands its palette
and presents the resulting picture through Metal. Direct3D uses the game's DirectX 6, pre-transformed triangles
and the fixed-function Metal renderer in `src/renderer`; this game does not use Dungeon Siege II's HLSL effects.

The original simulation and sprite animation run at 25 ticks per second. `D2_FPS=60|120|display` enables the
`d2smooth.c` draw scheduler and interpolates moving paths without changing game ticks or saved positions. With
that scheduler active, the host defaults `DSR_FPSCAP` to zero: the generic automatic limiter would otherwise hold
120 FPS at 60 for about ten seconds, then add another wait to every frame. An explicit `DSR_FPSCAP` still applies.
Original-rate modes keep their existing limiter. That limiter now sleeps closer to its deadline before spinning.

`DS_FRAME_TRACE=/absolute/path.csv` records completed presentations. Shutdown detaches the trace under a mutex,
so delayed GPU callbacks cannot access freed samples. Unfinished or inconsistent timestamps are omitted.
A reduced `DSR_RINGMB` test buffer grows when an upload or complete draw would exceed it; the default remains
256 MiB. Wrapping alone cannot accommodate an allocation larger than the entire buffer.
`DS_TEST=1` keeps window activation changes from pausing or minimizing background tests; normal focus behavior
is unchanged. Screenshots and command-file input require test mode.

The runtime lock table preserves live entries past deleted hash slots, preventing a second host mutex from being
created for the same guest critical section.

`select` follows Windows for the except set: only out-of-band data or a failed non-blocking connect. macOS's `poll`
reports POLLPRI with POLLHUP when the other end closes; reported as an exception, the game's TCP/IP thread skipped the
closed connection without reading it, spun in `select` and outlived the game's 2-second wait at exit, which then freed
the connections under it ([issue 2](https://github.com/Joshspeakman/diablo-2-macos/issues/2)). As with Windows'
ExitProcess, other guest threads now stop at their next Windows call once a thread calls ExitProcess (`w32: thread …
stopped` in the log; one that faults meanwhile ends the process without a report). That alone did not prevent the
fault: the game frees the connections in its own exit code, before ExitProcess. `game_test.py --only tcpexit` quits a host through the game's menus with a
client still connected.

## The downloaded app

`recomp/setup/make_release.sh <game folder> <tag>` builds "Diablo II.app", `Diablo-II.dmg` and `Diablo-II.zip` in
`~/ProjectBuilds/<clone's name>/release`. The app holds the runtime, the launch window, the recompiler scripts setup runs
(`ship_tools.py`) and a toolkit (clang, lld, Python, Capstone: `make_toolkit.sh`); `setup.py` builds the game from the
player's copy on their Mac, into `~/Games/Diablo II`, and again by itself when an update changes those scripts.
`check_release.py` fails the release for game code or files, pictures, a binary that needs a newer macOS than 14.0, a file
that names the Mac it was built on (its home folder, its account), or a part without its license text (`licenses.py`; the
texts of the toolkit are in `setup/licenses/`). `setup/dev/dropin_test.sh` installs a built app in a scratch home folder
and starts the game.

`recomp/setup` is shared by the ports and kept here: the others copy it whole, and only their `game.json` differs.

## Validation

```sh
recomp/tests/run_tests.sh
python3 recomp/tests/game_test.py --game "/path/to/Diablo II" --only d3d,zoom
clang -O2 recomp/tests/frame_wait_test.c -o /tmp/d2-frame-wait && /tmp/d2-frame-wait
clang -O1 -g -fsanitize=thread recomp/tests/frame_trace_test.c -o /tmp/d2-frame-trace && /tmp/d2-frame-trace
```

The suite checks Metal scaling/gamma, renderer buffer source bounds and oversized upload/draw reservations under ASAN, concurrent trace shutdown,
critical-section collision/deletion semantics, launcher settings, audio reverb and the local game-list protocol. The Direct3D game test includes 60/120 FPS
movement readbacks shortly after loading, plus perspective, display resolution and wide-screen checks. Tests
use scratch characters and data directories, leaving installed saves alone. The pacing microbenchmark reports
CPU time and deadline lateness; it does not measure game FPS.

The October 2026 visual reference is tracked in [issue 1](https://github.com/Joshspeakman/diablo-2-macos/issues/1).
It uses the original 1.14d executable under Proton, 800×600 windowed software rendering, with no D2GL or FreeRes.
The camp's High/Medium lighting and blended-shadow settings can be compared against the native GDI mode using
the supplied isolated character. It is not a reference for the optional remastered or perspective modes.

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
