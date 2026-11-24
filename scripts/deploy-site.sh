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

gh release download "$TAG" --pattern 'Vinyl.zip' --pattern 'Vinyl.zip.sha256' --dir "$OUT"
EXPECTED=$(awk '{print $1}' "$OUT/Vinyl.zip.sha256")
ACTUAL=$(shasum -a 256 "$OUT/Vinyl.zip" | awk '{print $1}')
[ "$EXPECTED" = "$ACTUAL" ] || { echo "Checksum mismatch: $ACTUAL != $EXPECTED" >&2; exit 1; }
printf '%s  Vinyl.zip\n' "$ACTUAL" > "$OUT/Vinyl.zip.sha256"

SIZE=$(stat -f %z "$OUT/Vinyl.zip" | awk '{printf "%.1f", $1/1048576}')
sed -e "s/SHA_PLACEHOLDER/$ACTUAL/" -e "s/SIZE_MB/$SIZE/g" site/index.html > "$OUT/index.html"
cp site/icon.png site/menu.png site/scene-*.jpg "$OUT/"

[ "${DRY_RUN:-}" = 1 ] && exit 0
netlify deploy --prod --no-build --dir "$OUT" --site "${NETLIFY_SITE:-9e5de61b-c0e2-4245-89bd-b3277fc7a521}"
