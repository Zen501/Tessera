#!/bin/zsh
# Builds Tessera-<version>.zip for a GitHub release: both apps, for Apple silicon and Intel. Needs the full Xcode.
# The Release workflow runs this for every tag. `Scripts/release.sh notes` only prints what's new in this version.
set -euo pipefail
cd "${0:A:h}/.."
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"

if [[ "${1:-}" == notes ]]; then
    awk -v v="## $VERSION" '$0 == v {on = 1; next} /^## / {on = 0} on' CHANGELOG.md
    exit
fi
[[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Terminal-Info.plist)" == "$VERSION" ]] || { echo "The two Info.plist files have different versions."; exit 1 }
if [[ -n "${GITHUB_REF_NAME:-}" && "$GITHUB_REF_NAME" != "v$VERSION" ]]; then echo "The tag is $GITHUB_REF_NAME, but Info.plist says $VERSION."; exit 1; fi

for p in Tessera TesseraTerminal; do swift build -c release --arch arm64 --arch x86_64 --product $p; done
BIN="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
rm -rf dist; mkdir -p dist/new

# app, program, Info.plist, icon
bundle() {
    local app="dist/new/$1.app"
    mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
    cp "$BIN/$2" "$app/Contents/MacOS/$2"
    cp "Resources/$3" "$app/Contents/Info.plist"
    cp "Resources/$4.icns" "$app/Contents/Resources/$4.icns"
    # With a "Developer ID Application" certificate in SIGN_AS, people keep their permissions across updates.
    codesign --force --sign "${SIGN_AS:--}" "$app"
    codesign --verify --strict "$app"
}
bundle Tessera Tessera Info.plist Tessera
bundle "Tessera Terminal" TesseraTerminal Terminal-Info.plist Terminal

# Tessera's updater looks for exactly this name.
(cd dist/new && zip -qry "../Tessera-$VERSION.zip" "Tessera.app" "Tessera Terminal.app")
shasum -a 256 "dist/Tessera-$VERSION.zip"
