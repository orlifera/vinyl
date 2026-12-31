#!/bin/bash
# Publish the landing page (site/) to Netlify with the apps from a GitHub release.
#   scripts/deploy-site.sh               # the newest release
#   scripts/deploy-site.sh v0.1.0        # or a tagged one
#   scripts/deploy-site.sh latest        # or the newest build from main (a pre-release)
#   DRY_RUN=1 scripts/deploy-site.sh     # only build site/dist
# Needs: gh (signed in) and netlify (signed in, site linked).
# The apps come from the release, never from this Mac: a local build can carry the
# name on the signing certificate.
set -euo pipefail
cd "$(dirname "$0")/.."

TAG="${1:-$(gh release view --json tagName -q .tagName)}"
OUT=site/dist
SITE_URL="${SITE_URL:-https://vinyl-desktop.netlify.app}"   # the address search engines should list; no trailing slash
rm -rf "$OUT" && mkdir -p "$OUT"

gh release download "$TAG" --dir "$OUT" \
  --pattern 'Vinyl.zip' --pattern 'Vinyl.zip.sha256' \
  --pattern 'Vinyl-win-x64.zip' --pattern 'Vinyl-win-x64.zip.sha256' \
  --pattern 'Vinyl-win-arm64.zip' --pattern 'Vinyl-win-arm64.zip.sha256'

# Verify each zip against the checksum CI published and the one GitHub recorded for the release;
# rewrite the .sha256 with just the bare file name.
DIGESTS=$(gh release view "$TAG" --json assets -q '.assets[]|"\(.name) \(.digest)"')
verify() {
  local zip="$1" expected actual recorded
  expected=$(awk '{print $1}' "$OUT/$zip.sha256")
  actual=$(shasum -a 256 "$OUT/$zip" | awk '{print $1}')
  [ "$expected" = "$actual" ] || { echo "Checksum mismatch for $zip: $actual != $expected" >&2; exit 1; }
  recorded=$(awk -v f="$zip" '$1 == f {print $2}' <<<"$DIGESTS")
  [ "$recorded" = "sha256:$actual" ] || { echo "Checksum mismatch for $zip: $actual, GitHub has ${recorded:-none}" >&2; exit 1; }
  printf '%s  %s\n' "$actual" "$zip" > "$OUT/$zip.sha256"
  echo "$actual"
}
size_mb() { stat -f %z "$OUT/$1" | awk '{printf "%.1f", $1/1048576}'; }

SHA=$(verify Vinyl.zip)
WIN_SHA=$(verify Vinyl-win-x64.zip)
verify Vinyl-win-arm64.zip > /dev/null

# Windows placeholders first: SIZE_MB / SHA_PLACEHOLDER are substrings of them.
sed -e "s|__SITE_URL__|$SITE_URL|g" \
    -e "s/WIN_SHA_PLACEHOLDER/$WIN_SHA/g" \
    -e "s/WIN_SIZE_MB/$(size_mb Vinyl-win-x64.zip)/g" \
    -e "s/ARM_SIZE_MB/$(size_mb Vinyl-win-arm64.zip)/g" \
    -e "s/SHA_PLACEHOLDER/$SHA/g" \
    -e "s/SIZE_MB/$(size_mb Vinyl.zip)/g" \
    site/index.html > "$OUT/index.html"
for f in robots.txt sitemap.xml; do
  sed -e "s|__SITE_URL__|$SITE_URL|g" -e "s/__DATE__/$(date +%F)/g" "site/$f" > "$OUT/$f"
done
cp site/*.webp site/*.woff2 site/icon.png site/apple-touch-icon.png site/share.jpg site/_headers site/_redirects site/spotify-callback.html "$OUT/"

echo "Built $OUT with Vinyl $TAG ($(size_mb Vinyl.zip) MB)"

[ "${DRY_RUN:-}" = 1 ] && exit 0
netlify deploy --prod --no-build --dir "$OUT" --site "${NETLIFY_SITE:-bfa0f05e-e6ac-4f99-a034-de212ef87ec5}"
