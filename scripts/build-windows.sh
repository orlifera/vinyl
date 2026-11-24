#!/usr/bin/env bash
# Cross-builds Vinyl for Windows from macOS or Linux (needs the .NET 10 SDK). Same output as
# scripts/build-windows.ps1:
#   scripts/build-windows.sh            -> build/windows/Vinyl-win-x64.zip
#   scripts/build-windows.sh win-arm64  -> build/windows/Vinyl-win-arm64.zip
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
RID="${1:-win-x64}"
OUT="build/windows/$RID/Vinyl"

echo "==> Publishing ($RID, release, self-contained)"
rm -rf "$OUT"
dotnet publish windows/src/Vinyl.Windows/Vinyl.Windows.csproj -c Release -r "$RID" --self-contained true \
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:DebugType=none -o "$OUT"

ZIP="build/windows/Vinyl-$RID.zip"
echo "==> Zipping $ZIP"
rm -f "$ZIP"
(cd "build/windows/$RID" && zip -qr "../Vinyl-$RID.zip" Vinyl)
(cd build/windows && shasum -a 256 "Vinyl-$RID.zip" > "Vinyl-$RID.zip.sha256")
echo "Done: $ROOT/$ZIP"
