#!/bin/zsh
# Builds Tessera-<version>.zip for a GitHub release: all three apps, for Apple silicon and Intel. Needs the full Xcode.
# The Release workflow runs this for every tag. `Scripts/release.sh notes` only prints what's new in this version.
set -euo pipefail
cd "${0:A:h}/.."
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/Info.plist)"

if [[ "${1:-}" == notes ]]; then
    # A release that sums up several versions has notes of its own.
    if [[ -f "docs/releases/$VERSION.md" ]]; then cat "docs/releases/$VERSION.md"; exit; fi
    awk -v v="## $VERSION" '$0 == v {on = 1; next} /^## / {on = 0} on' CHANGELOG.md
    exit
fi
for f in Terminal Browser; do [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Resources/$f-Info.plist)" == "$VERSION" ]] || { echo "$f-Info.plist has another version."; exit 1 }; done
if [[ -n "${GITHUB_REF_NAME:-}" && "$GITHUB_REF_NAME" != "v$VERSION" ]]; then echo "The tag is $GITHUB_REF_NAME, but Info.plist says $VERSION."; exit 1; fi

for p in Tessera TesseraTerminal TesseraBrowser; do swift build -c release --arch arm64 --arch x86_64 --product $p; done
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
bundle "Tessera Browser" TesseraBrowser Browser-Info.plist Browser

# Tessera's updater looks for exactly this name.
(cd dist/new && zip -qry "../Tessera-$VERSION.zip" "Tessera.app" "Tessera Terminal.app" "Tessera Browser.app")
shasum -a 256 "dist/Tessera-$VERSION.zip"
