#!/bin/bash
# Publish vinyl-for-friends.netlify.app: it sends visitors to the landing page's address, and
# still serves the callback page the Fire TV app uses to sign in to Spotify. Only needed when
# site/spotify-callback.html or site/old-address/ changes.
# Needs: netlify (signed in).
set -euo pipefail
cd "$(dirname "$0")/.."

OUT=site/dist-old
rm -rf "$OUT" && mkdir -p "$OUT"
cp site/old-address/_redirects site/spotify-callback.html "$OUT/"

[ "${DRY_RUN:-}" = 1 ] && exit 0
netlify deploy --prod --no-build --dir "$OUT" --site 9e5de61b-c0e2-4245-89bd-b3277fc7a521
