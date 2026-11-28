#!/bin/bash
# Publish the friends landing page (site/) to Netlify with the newest CI build.
#   scripts/deploy-site.sh            # uses the rolling "latest" release
#   scripts/deploy-site.sh v1.0.0     # or a tagged release
# Needs: gh (signed in, works with the private repo) and netlify (signed in, site linked).
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:-latest}"
OUT=site/dist
rm -rf "$OUT" && mkdir -p "$OUT"

gh release download "$TAG" --dir "$OUT" \
  --pattern 'Vinyl.zip' --pattern 'Vinyl.zip.sha256' \
  --pattern 'Vinyl-win-x64.zip' --pattern 'Vinyl-win-x64.zip.sha256' \
  --pattern 'Vinyl-win-arm64.zip' --pattern 'Vinyl-win-arm64.zip.sha256'

# Verify each zip against the checksum CI published; rewrite the .sha256 with just the bare file name.
verify() {
  local zip="$1" expected actual
  expected=$(awk '{print $1}' "$OUT/$zip.sha256")
  actual=$(shasum -a 256 "$OUT/$zip" | awk '{print $1}')
  [ "$expected" = "$actual" ] || { echo "Checksum mismatch for $zip: $actual != $expected" >&2; exit 1; }
  printf '%s  %s\n' "$actual" "$zip" > "$OUT/$zip.sha256"
  echo "$actual"
}
size_mb() { stat -f %z "$OUT/$1" | awk '{printf "%.1f", $1/1048576}'; }

SHA=$(verify Vinyl.zip)
WIN_SHA=$(verify Vinyl-win-x64.zip)
verify Vinyl-win-arm64.zip > /dev/null

# Windows placeholders first: SIZE_MB / SHA_PLACEHOLDER are substrings of them.
sed -e "s/WIN_SHA_PLACEHOLDER/$WIN_SHA/g" \
    -e "s/WIN_SIZE_MB/$(size_mb Vinyl-win-x64.zip)/g" \
    -e "s/ARM_SIZE_MB/$(size_mb Vinyl-win-arm64.zip)/g" \
    -e "s/SHA_PLACEHOLDER/$SHA/g" \
    -e "s/SIZE_MB/$(size_mb Vinyl.zip)/g" \
    site/index.html > "$OUT/index.html"
cp site/icon.png site/menu.png site/scene-*.jpg site/spotify-callback.html "$OUT/"

[ "${DRY_RUN:-}" = 1 ] && exit 0
netlify deploy --prod --no-build --dir "$OUT" --site "${NETLIFY_SITE:-9e5de61b-c0e2-4245-89bd-b3277fc7a521}"
