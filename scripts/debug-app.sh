#!/usr/bin/env bash
# Builds a Debug Vinyl.app into ./build/debug, with its scenes and textures. Only for the tests of the screens.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build
APP="build/debug/Vinyl.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build --show-bin-path)/Vinyl" "$APP/Contents/MacOS/Vinyl"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Assets/Scenes Assets/Textures "$APP/Contents/Resources/"
codesign --force -s - "$APP"
