# Notices and credits

**Diablo II** and **Diablo II: Lord of Destruction** © Blizzard Entertainment. This project contains no part of the
game. The installer recompiles the executable of a copy the user owns, after verifying its checksum, and the app reads
the game's data from that copy. The launch window's art is decoded from the player's own archives at install time.

In the downloaded app only, to build the game on the player's Mac (`recomp/setup/make_toolkit.sh`):
- **LLVM, Clang and LLD** (Apache-2.0 with LLVM exceptions), with Polly (the same), isl and IMath (both MIT) in them. https://llvm.org
- **Python** (PSF License 2), built by python-build-standalone, with OpenSSL, SQLite, Expat, libffi, mpdecimal, bzip2, XZ
  Utils, libuuid, HACL* and BLAKE2 in it. https://www.python.org, https://github.com/astral-sh/python-build-standalone
- **Capstone** (BSD). https://www.capstone-engine.org

The app has the full license texts in `Contents/Resources/Licenses` (Diablo II menu > Licenses...);
`recomp/setup/licenses.py` puts them there and the release check fails without them.

Used at build time from source (installed into `recomp/.venv` with pip, not redistributed here):
- **Capstone** (BSD) — disassembly for the recompiler. https://www.capstone-engine.org/
- **Unicorn** (GPL-2.0) — x86 emulation, used only by the development harness to compare the recompiled code with
  the original. https://www.unicorn-engine.org/

The recompiler, runtime and renderer started from the Dungeon Siege ports (dungeon-siege-macos,
dungeon-siege-2-macos) by the same author.

Formats this project reads were implemented from public descriptions: the MPQ archive format (as documented by the
modding community, e.g. StormLib's documentation), the DC6 sprite format, and Microsoft's DirectDraw, DirectSound,
GDI and Winsock documentation. No code was taken from other projects. `src/dsr/dsr_snapshot.bin` records the
device capabilities that DirectDraw reports on Windows 11 with an NVIDIA driver, for the Direct3D 7 path the Dungeon
Siege port uses; Diablo II does not use it.
