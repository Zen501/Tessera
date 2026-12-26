#!/bin/zsh
# Builds Tessera, its terminal and its browser, puts them in ~/Applications and opens Tessera. Double-click, or run it from Terminal.
# Everything printed here is also saved to build.log.
cd "${0:A:h}" || exit 1
exec > >(tee build.log) 2>&1
set -o pipefail

fail() { echo; echo "Not installed: $1"; exit 1 }

echo "macOS $(sw_vers -productVersion), $(uname -m)"
if ! xcrun --find swift >/dev/null 2>&1; then
    xcode-select --install 2>/dev/null
    fail "Apple's command line tools are missing. Finish the installer that just opened, then run this again."
fi
swift --version 2>&1 | head -1

echo "Building. The first time takes a few minutes."
# Built outside this folder, so iCloud, Obsidian and friends don't try to sync it.
BUILD="$HOME/Library/Caches/dev.tessera.shell/build"
build() { swift build -c release --product Tessera --build-path "$BUILD" && swift build -c release --product TesseraTerminal --build-path "$BUILD" }
if ! build; then
    # Apple's newest SDK sometimes needs the full Xcode. The tools usually include the previous one too.
    OLDER=(/Library/Developer/CommandLineTools/SDKs/MacOSX26*.sdk(N/On))
    (( $#OLDER )) || fail "the build stopped with the errors above."
    echo; echo "Trying again with ${OLDER[1]:t}."
    export SDKROOT="$OLDER[1]"
    BUILD="$BUILD-older-sdk"
    build || fail "the build stopped with the errors above."
fi
BIN="$(swift build -c release --build-path "$BUILD" --show-bin-path)"
[[ -x "$BIN/Tessera" && -x "$BIN/TesseraTerminal" ]] || fail "the build finished but made no program."

# The browser is extra. If it can't be built, everything else still is.
swift build -c release --product TesseraBrowser --build-path "$BUILD" || echo "The browser couldn't be built, so it's left out. The errors are above."

APP="$HOME/Applications/Tessera.app"
BROWSER="$HOME/Applications/Tessera Browser.app"
TERMINAL="$HOME/Applications/Tessera Terminal.app"
WORK="$(mktemp -d)"
STAGE="$WORK/Tessera.app"
STAGE_TERMINAL="$WORK/Tessera Terminal.app"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources" "$STAGE_TERMINAL/Contents/MacOS" "$STAGE_TERMINAL/Contents/Resources" "$HOME/Applications"
cp "$BIN/Tessera" "$STAGE/Contents/MacOS/Tessera" || fail "couldn't copy the program."
cp Resources/Info.plist "$STAGE/Contents/Info.plist"
cp Resources/Tessera.icns "$STAGE/Contents/Resources/Tessera.icns"
cp "$BIN/TesseraTerminal" "$STAGE_TERMINAL/Contents/MacOS/TesseraTerminal" || fail "couldn't copy the terminal."
cp Resources/Terminal-Info.plist "$STAGE_TERMINAL/Contents/Info.plist"
cp Resources/Terminal.icns "$STAGE_TERMINAL/Contents/Resources/Terminal.icns"

# macOS ties the Accessibility permission to the signature. With a certificate it lasts across
# builds. Without one, every build looks like a new app and needs the permission again.
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development|Developer ID Application/ {print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" "$STAGE" || fail "couldn't sign the app."
codesign --force --sign "${IDENTITY:--}" "$STAGE_TERMINAL" || fail "couldn't sign the terminal."
if [[ -x "$BIN/TesseraBrowser" ]]; then
    STAGE_BROWSER="$WORK/Tessera Browser.app"
    mkdir -p "$STAGE_BROWSER/Contents/MacOS" "$STAGE_BROWSER/Contents/Resources"
    cp "$BIN/TesseraBrowser" "$STAGE_BROWSER/Contents/MacOS/TesseraBrowser" && cp Resources/Browser-Info.plist "$STAGE_BROWSER/Contents/Info.plist" && cp Resources/Browser.icns "$STAGE_BROWSER/Contents/Resources/Browser.icns" \
        && codesign --force --sign "${IDENTITY:--}" "$STAGE_BROWSER" || STAGE_BROWSER=""
fi

# Ask a running copy to quit properly, so it puts every window back first.
if pgrep -x Tessera >/dev/null; then
    pkill -TERM -x Tessera
    for _ in {1..20}; do pgrep -x Tessera >/dev/null || break; sleep 0.5; done
    # Taking the permission from a running copy could freeze the mouse and keyboard, so it has to be gone by then.
    pgrep -x Tessera >/dev/null && { pkill -KILL -x Tessera; sleep 1; }
fi
[[ -d "$APP" ]] && rm -rf "$APP"
mv "$STAGE" "$APP" || fail "couldn't move the app to $HOME/Applications."

# Programs may still be running in the terminal, so a running one is never closed. macOS keeps using the
# old copy until it quits, and the next start is the new one.
[[ -d "$TERMINAL" ]] && rm -rf "$TERMINAL"
mv "$STAGE_TERMINAL" "$TERMINAL" || fail "couldn't move the terminal to $HOME/Applications."
if [[ -n "$STAGE_BROWSER" ]]; then
    [[ -d "$BROWSER" ]] && rm -rf "$BROWSER"
    mv "$STAGE_BROWSER" "$BROWSER"
    pgrep -x TesseraBrowser >/dev/null && echo "Tessera Browser is open. Quit and reopen it to get the new version."
fi
pgrep -x TesseraTerminal >/dev/null && echo "Tessera Terminal is open. Quit and reopen it to get the new version."
if [[ -z "$IDENTITY" ]]; then
    tccutil reset Accessibility dev.tessera.shell >/dev/null 2>&1
    # The same goes for seeing other windows: an old entry looks switched on, but isn't for this build.
    tccutil reset ScreenCapture dev.tessera.shell >/dev/null 2>&1
fi

mkdir -p "$HOME/.local/bin"
ln -sf "$APP/Contents/MacOS/Tessera" "$HOME/.local/bin/tessera"
ln -sf "$TERMINAL/Contents/MacOS/TesseraTerminal" "$HOME/.local/bin/tesserafetch"

open "$APP"
echo
echo "Installed in $APP"
echo "The terminal is in $TERMINAL"
[[ -d "$BROWSER" ]] && echo "The browser is in $BROWSER"
FISH=""
for f in /opt/homebrew/bin/fish /usr/local/bin/fish /opt/local/bin/fish "$HOME/.homebrew/bin/fish"; do [[ -x "$f" ]] && FISH="$f"; done
[[ -z "$FISH" ]] && echo "fish isn't installed yet. In the terminal, choose Shell > Set Up fish."
echo "Now turn on Tessera in System Settings > Privacy & Security > Accessibility."
