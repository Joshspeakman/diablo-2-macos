#!/bin/bash
# install.sh --game-dir <Diablo II folder> [--app-dir DIR] [--data-dir DIR] [--in-place]
# install.sh --nightly                 installs "Diablo II Nightly.app" next to the stable app: the newest experimental
#                                      work (the repository's nightly branch, fetched from GitHub and built in
#                                      build/nightly; this checkout is left as it is). It shares the data folder (saves
#                                      and settings) with the stable app. Run it again to update.
#
# With no game option, the game folder of an app already installed is used again (reinstall or update); failing that,
# the usual places a Diablo II installation lives on a Mac are searched (Wine and CrossOver bottles, /Applications).
#
# Builds the natively recompiled Diablo II from your own copy (version 1.14d: Game.exe and the game's .mpq archives,
# as Blizzard's last classic patch installs them; Lord of Destruction optional) and installs "Diablo II Native.app"
# (no Wine, no Rosetta). The game folder is only read: settings, saves and logs go to the data folder (default
# ~/Games/Diablo2Native; characters in drive_c/Users/player/Saved Games/Diablo II). Needs the Xcode command line tools
# and python3 (the recompiler installs capstone with pip into recomp/.venv).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
GAME=""; APPS="$HOME/Applications"; DATA="$HOME/Games/Diablo2Native"
NIGHTLY=""; AS_NIGHTLY=""; ARGS=()
D2_SHA=631066c1649c4ea9ffe48bf97e24c00bca1f7a6759c21150f1a79982589adaaf     # Game.exe of the 1.14d patch
IN_PLACE=""
while [ $# -gt 0 ]; do
  case "$1" in --in-place) IN_PLACE=1; ARGS+=("$1"); shift; continue;; esac
  case "$1" in --nightly) NIGHTLY=1; shift; continue;; --as-nightly) AS_NIGHTLY=1; shift; continue;; esac
  ARGS+=("$1"); [ $# -gt 1 ] && case "$1" in --*) case "$2" in --*) ;; *) ARGS+=("$2");; esac;; esac
  case "$1" in
    --game-dir) GAME="$2"; shift 2;; --app-dir) APPS="$2"; shift 2;; --data-dir) DATA="$2"; shift 2;;
    *) echo "unknown option $1"; exit 1;;
  esac
done
# the stable app, or (--as-nightly, used by --nightly) the nightly one next to it
APP_NAME="Diablo II Native"; APP_SHOWN="Diablo II"; APP_ID=native; APP_LOG=Diablo2Native
[ -n "$AS_NIGHTLY" ] && { APP_NAME="Diablo II Nightly"; APP_SHOWN="Diablo II Nightly"; APP_ID=nightly; APP_LOG=Diablo2Nightly; }
installed_game() {     # the game folder an installed app was set up with (for reinstalls and updates)
  local a L v x; for a in "Diablo II Native" "Diablo II Nightly"; do
    L="$APPS/$a.app/Contents/MacOS/launcher"; [ -f "$L" ] || continue
    v="$(grep -m1 '^DEF_GAME=' "$L" | cut -d= -f2-)"           # shell-quoted (printf %q)
    if [ -n "$v" ]; then eval "x=$v"; printf '%s\n' "$x"; return 0; fi
  done; return 0
}
found_game() {        # a Diablo II 1.14d installation in the usual places (the first Game.exe with the right hash)
  local d
  for d in "$HOME"/Games/*/prefix/drive_c/"Program Files"*/"Diablo II"* "$HOME"/Games/*/drive_c/"Program Files"*/"Diablo II"* \
           "$HOME/Library/Application Support/CrossOver/Bottles"/*/drive_c/"Program Files"*/"Diablo II"* \
           "$HOME"/.wine/drive_c/"Program Files"*/"Diablo II"* /Applications/"Diablo II"* "$HOME"/Games/"Diablo II"*; do
    [ -f "$d/Game.exe" ] && [ "$(shasum -a 256 "$d/Game.exe" | cut -d' ' -f1)" = "$D2_SHA" ] && { printf '%s\n' "$d"; return 0; }
  done; return 0
}
# --nightly: fetch the nightly branch into build/nightly and let its own install.sh install the nightly app
if [ -n "$NIGHTLY" ] && [ -z "$AS_NIGHTLY" ]; then
  command -v git >/dev/null || { echo "git is needed for --nightly"; exit 1; }
  W="$HERE/build/nightly"; echo "== fetching the nightly branch"
  git -C "$HERE" fetch -q origin nightly
  git -C "$HERE" worktree prune
  if [ -e "$W/.git" ]; then git -C "$W" checkout -q -f --detach origin/nightly
  else mkdir -p "$HERE/build"; git -C "$HERE" worktree add -q -f --detach "$W" origin/nightly; fi
  echo "== nightly: $(git -C "$W" log -1 --format='%h %s')"
  [ -e "$W/recomp/.venv" ] || [ ! -d "$HERE/recomp/.venv" ] || ln -s "$HERE/recomp/.venv" "$W/recomp/.venv"   # share the tools
  if [ -z "$GAME" ]; then G="$(installed_game)"; [ -n "$G" ] && ARGS+=(--game-dir "$G"); fi
  exec "$W/install.sh" --as-nightly ${ARGS[@]+"${ARGS[@]}"}
fi
[ -n "$GAME" ] || GAME="$(installed_game)"
[ -n "$GAME" ] || { GAME="$(found_game)"; [ -n "$GAME" ] && echo "== found Diablo II in $GAME"; }
[ -n "$GAME" ] || { echo "usage: install.sh --game-dir <Diablo II folder> (the folder with Game.exe and the .mpq archives)"; exit 1; }
GAME="$(cd "$GAME" && pwd)"
for tool in clang python3; do command -v $tool >/dev/null || { echo "$tool is missing: install the Xcode command line tools (xcode-select --install)"; exit 1; }; done
[ "$(uname -m)" = arm64 ] || { echo "the native build is for Apple Silicon Macs"; exit 1; }
EXE="$GAME/Game.exe"
[ -f "$EXE" ] || { echo "no Game.exe in $GAME"; exit 1; }
[ "$(shasum -a 256 "$EXE" | cut -d' ' -f1)" = "$D2_SHA" ] || { echo "$EXE is not Diablo II 1.14d (update the game to 1.14d first: Blizzard's last classic patch)"; exit 1; }
for f in d2data.mpq d2char.mpq d2sfx.mpq d2music.mpq d2speech.mpq d2video.mpq binkw32.dll SmackW32.dll ijl11.dll D2.LNG; do
  [ -f "$GAME/$f" ] || { echo "the game folder has no $f: point --game-dir at a complete Diablo II installation"; exit 1; }
done
echo "== recompiling $EXE (a few minutes)"
"$HERE/recomp/build.sh" "$EXE"
"$HERE/recomp/tools/build_app.sh" "$HERE/recomp/work/full" >/dev/null

# absolute and without a trailing slash before they are compared (is the game already the data folder's copy?) and
# kept (the launcher and the updater use them from any working directory)
mkdir -p "$DATA" "$APPS"; DATA="$(cd "$DATA" && pwd)"; APPS="$(cd "$APPS" && pwd)"; GAME="$(cd "$GAME" && pwd)"
A="$APPS/$APP_NAME.app"; echo "== installing $A"
# the new app is put together beside the installed one (N) and only swapped in once it is complete, so an install or
# update that stops part way (a full disk, a failed copy, the window closed) leaves the app that was there as it was
N="$A.new"; rm -rf "$N"; trap 'rm -rf "$N"' EXIT
mkdir -p "$N/Contents/MacOS" "$N/Contents/Resources"
cp "$HERE/recomp/work/full/app/Diablo2Native" "$HERE/recomp/work/full/app/shaders.metal" "$HERE/recomp/work/full/app/dsr_snapshot.bin" "$N/Contents/MacOS/"
cp "$HERE/recomp/work/Game.exe" "$N/Contents/Resources/Game.exe"
# The game is copied into the data folder (game-files) and the app reads it from there, so the folder it was installed
# from is no longer needed and can be deleted. On a Mac the copy is an APFS clone: it takes no extra space. Updates and
# reinstalls keep using the copy. --in-place reads the given folder instead (nothing is copied).
if [ -z "$IN_PLACE" ]; then case "$GAME/" in "$DATA"/*) ;; *)
  GF="$DATA/game-files"; echo "== copying the game from $GAME into $GF"
  mkdir -p "$DATA"; rm -rf "$GF.part"
  if [ "$(uname -s)" = Darwin ]; then cp -cRL "$GAME" "$GF.part" 2>/dev/null || { rm -rf "$GF.part"; cp -RL "$GAME" "$GF.part"; }
  else cp -RL --reflink=auto "$GAME" "$GF.part"; fi
  rm -rf "$GF"; mv "$GF.part" "$GF"
  echo "== the app reads the game from $GF: $GAME is no longer needed (delete it to free the space)"; GAME="$GF";;
esac; fi
Q_APPS=$(printf '%q' "$APPS")
Q_GAME=$(printf '%q' "$GAME"); Q_DATA=$(printf '%q' "$DATA")      # shell-quoted: any folder name is only data
# updates from the launcher: the branch this app follows (main, or nightly for Nightly), the commit it was built from and
# the checkout it was installed from; its updater fetches the branch into a worktree there and rebuilds the app from it
U_BRANCH=main; U_DIR=stable; [ -n "$AS_NIGHTLY" ] && { U_BRANCH=nightly; U_DIR=nightly; }
U_REPO="$(git -C "$HERE" rev-parse --path-format=absolute --git-common-dir 2>/dev/null || true)"; U_REPO="${U_REPO%/.git}"
U_BUILT="$(git -C "$HERE" rev-parse HEAD 2>/dev/null || true)"
if [ -n "$U_REPO" ] && [ -n "$U_BUILT" ] && git -C "$U_REPO" remote get-url origin >/dev/null 2>&1; then
  cat > "$N/Contents/MacOS/update" <<UPDATE
#!/bin/bash
# $APP_NAME updater (generated by install.sh): "update --check" prints the newest commit of $U_BRANCH on GitHub;
# "update" fetches it into a worktree of the checkout this app was installed from and rebuilds the app from it
set -euo pipefail
REPO=$(printf '%q' "$U_REPO"); BRANCH=$U_BRANCH; W="\$REPO/build/$U_DIR"
export GIT_TERMINAL_PROMPT=0                              # never wait for a password prompt
if [ "\${1:-}" = --check ]; then git -C "\$REPO" ls-remote origin "refs/heads/\$BRANCH" | cut -f1; exit 0; fi
echo "== fetching \$BRANCH from GitHub"
git -C "\$REPO" fetch -q origin "\$BRANCH"
git -C "\$REPO" worktree prune
if [ -e "\$W/.git" ]; then git -C "\$W" checkout -q -f --detach "origin/\$BRANCH"
else mkdir -p "\$REPO/build"; git -C "\$REPO" worktree add -q -f --detach "\$W" "origin/\$BRANCH"; fi
echo "== \$BRANCH: \$(git -C "\$W" log -1 --format='%h %s')"
[ -e "\$W/recomp/.venv" ] || [ ! -d "\$REPO/recomp/.venv" ] || ln -s "\$REPO/recomp/.venv" "\$W/recomp/.venv"   # share the tools
exec "\$W/install.sh" --game-dir $Q_GAME --data-dir $Q_DATA --app-dir $Q_APPS $( [ -n "$IN_PLACE" ] && echo "--in-place" )$( [ -n "$AS_NIGHTLY" ] && echo " --as-nightly" )
UPDATE
  chmod +x "$N/Contents/MacOS/update"
fi
cat > "$N/Contents/MacOS/launcher" <<LAUNCH
#!/bin/bash
# $APP_NAME launcher (generated by install.sh)
DEF_GAME=$Q_GAME
DEF_DATA=$Q_DATA
GAME="\${DS_GAME_DIR:-\$DEF_GAME}"; DATA="\${DS_NATIVE_DATA:-\$DEF_DATA}"; DOCS="\$DATA/drive_c/Users/player/Documents"
mkdir -p "\$DOCS"
L="\$DATA/$APP_LOG.log"                                   # keep the log small: previous one as .old
[ -f "\$L" ] && [ "\$(stat -f %z "\$L")" -gt 5000000 ] && mv -f "\$L" "\$DATA/$APP_LOG.old.log"
B="\$(cd "\$(dirname "\$0")" && pwd)"
export DS_LOG_FILE="\$L"                                    # crash reports attach this app's own log
[ -x "\$B/update" ] && export DS_UPDATER="\$B/update" DS_UPDATE_BRANCH=$U_BRANCH DS_BUILT_COMMIT=$U_BUILT   # the launcher's Updates row
exec "\$B/Diablo2Native" --exe "\$B/../Resources/Game.exe" --game "\$GAME" --data "\$DATA" 2>>"\$L"
LAUNCH
chmod +x "$N/Contents/MacOS/launcher"
# The app's executable is the game itself (macOS recognises a game, and turns on Game Mode, only for a bundle whose
# executable is the program): it reads these settings when opened (the launcher script above is for the terminal)
P="$N/Contents/Resources/launch.plist"; plutil -create xml1 "$P"
plutil -insert game -string "$GAME" "$P"; plutil -insert data -string "$DATA" "$P"; plutil -insert log -string "$APP_LOG" "$P"
plutil -insert exe -string Game.exe "$P"; plutil -insert branch -string "$U_BRANCH" "$P"; plutil -insert built -string "$U_BUILT" "$P"
cat > "$N/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>$APP_NAME</string>
  <key>CFBundleDisplayName</key><string>$APP_SHOWN</string>
  <key>CFBundleIdentifier</key><string>io.github.diablo-2-macos.$APP_ID</string>
  <key>CFBundleExecutable</key><string>Diablo2Native</string>
  <key>CFBundleIconFile</key><string>icon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.14d</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.games</string>
  <key>GCSupportsGameMode</key><true/>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Diablo II hosts and joins TCP/IP games on your local network.</string>
</dict></plist>
PLIST
# the launch window's art: the main menu's backdrop and logo, decoded from the player's own archives, and frames of its
# cinematics (with ffmpeg, when it is installed)
"$HERE/recomp/.venv/bin/python" "$HERE/recomp/tools/d2art.py" "$GAME" "$DATA/art" >/dev/null 2>&1 \
  && echo "== the launch window's art: from your game's archives" || echo "   (the launch window's art couldn't be read; it shows a plain title)"
# the icon: that logo on the backdrop (tools/d2_icon.m; Nightly with its band), every size macOS asks for. The game's
# own icon is a 32x32, 16-colour one, too small for the Dock: only if the art couldn't be read
I="$(mktemp -d)"
if [ -f "$DATA/art/logo.png" ] && clang -fobjc-arc -framework AppKit "$HERE/recomp/tools/d2_icon.m" -o "$I/d2_icon" 2>/dev/null \
   && "$I/d2_icon" "$DATA/art/logo.png" "$DATA/art/backdrop.png" "$I/icon.png" $( [ -n "$AS_NIGHTLY" ] && echo --nightly ); then
  mkdir -p "$I/icon.iconset"
  for n in 16 32 128 256 512; do
    sips -z $n $n "$I/icon.png" --out "$I/icon.iconset/icon_${n}x${n}.png" >/dev/null
    sips -z $((2 * n)) $((2 * n)) "$I/icon.png" --out "$I/icon.iconset/icon_${n}x${n}@2x.png" >/dev/null
  done
  iconutil -c icns "$I/icon.iconset" -o "$N/Contents/Resources/icon.icns" 2>/dev/null || sips -s format icns "$I/icon.png" --out "$N/Contents/Resources/icon.icns" >/dev/null 2>&1 || true
elif python3 "$HERE/recomp/tools/extract_icon.py" "$EXE" "$I/ds.ico" 2>/dev/null && sips -s format png "$I/ds.ico" --out "$I/ds.png" >/dev/null 2>&1; then
  sips -z 512 512 "$I/ds.png" --out "$I/ds512.png" >/dev/null
  if [ -n "$AS_NIGHTLY" ] && clang -fobjc-arc -framework AppKit "$HERE/recomp/tools/nightly_icon.m" -o "$I/nightly_icon" 2>/dev/null \
     && "$I/nightly_icon" "$I/ds512.png" "$I/n.png" && sips -z 512 512 "$I/n.png" --out "$I/ds512.png" >/dev/null; then :; fi   # dark tile, NIGHTLY band
  sips -s format icns "$I/ds512.png" --out "$N/Contents/Resources/icon.icns" >/dev/null 2>&1 || true
fi
rm -rf "$I"
codesign --force --deep --sign - "$N" >/dev/null 2>&1 || true
rm -rf "$A.old"                                               # the swap: the old app goes only now
[ ! -e "$A" ] || mv "$A" "$A.old"
if ! mv "$N" "$A"; then [ ! -e "$A.old" ] || mv "$A.old" "$A"; echo "could not put the new app in place: the one that was there is kept"; exit 1; fi
rm -rf "$A.old"
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$A" 2>/dev/null || true
touch "$A"                                                    # Finder and the Dock pick up the new icon
echo "== done: $A (data in $DATA)"
