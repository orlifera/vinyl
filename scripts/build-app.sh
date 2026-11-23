#!/usr/bin/env bash
# Builds a Release universal Vinyl.app into ./build, ad-hoc signs it.
#   scripts/build-app.sh            -> build/Vinyl.app
#   scripts/build-app.sh --install  -> also copies to /Applications and relaunches
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

INSTALL=0
[[ "${1:-}" == "--install" ]] && INSTALL=1

ARCHS=(--arch arm64 --arch x86_64)
echo "==> Building (release, universal)"
swift build -c release "${ARCHS[@]}"
BIN_DIR="$(swift build -c release "${ARCHS[@]}" --show-bin-path)"

APP="build/Vinyl.app"
echo "==> Assembling $APP"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN_DIR/Vinyl" "$APP/Contents/MacOS/Vinyl"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp -R Assets/Scenes "$APP/Contents/Resources/Scenes"
cp -R Assets/Textures "$APP/Contents/Resources/Textures"
[[ -f Resources/AppIcon.icns ]] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"

echo "==> Signing (ad-hoc, hardened runtime)"
codesign --force --deep --options runtime \
  --entitlements Resources/Vinyl.entitlements -s - "$APP"

echo "==> Architectures: $(lipo -archs "$APP/Contents/MacOS/Vinyl")"

if [[ $INSTALL == 1 ]]; then
  echo "==> Installing to /Applications"
  pkill -x Vinyl 2>/dev/null || true
  rm -rf /Applications/Vinyl.app
  cp -R "$APP" /Applications/Vinyl.app
  open /Applications/Vinyl.app
fi
echo "Done: $ROOT/$APP"
