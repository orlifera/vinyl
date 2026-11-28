#!/usr/bin/env bash
# Builds Vinyl for Fire TV / Android TV into build/firetv/Vinyl-tv.apk.
# No Gradle: aapt2 + javac + d8 + apksigner from the Android SDK.
#   scripts/build-firetv.sh                    -> build/firetv/Vinyl-tv.apk
#   scripts/build-firetv.sh --install [ip]     -> also installs on the TV over adb and opens it
# Spotify Client ID: $SPOTIFY_CLIENT_ID, or the file firetv/spotify-client-id.txt.
# Scene art comes from the Mac app (VINYL_EXPORT_TV), so this runs on macOS.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

INSTALL=0; TV="${FIRETV:-}"
if [[ "${1:-}" == "--install" ]]; then INSTALL=1; TV="${2:-$TV}"; fi

SDK="${ANDROID_HOME:-$HOME/Library/Android/sdk}"
BT="$(ls -d "$SDK"/build-tools/* | sort -V | tail -1)"
PLATFORM="$(ls -d "$SDK"/platforms/android-* | sort -V | tail -1)"
ANDROID_JAR="$PLATFORM/android.jar"
ADB="$SDK/platform-tools/adb"
OUT=build/firetv
KEYSTORE="${FIRETV_KEYSTORE:-$HOME/.android/vinyl-tv.jks}"

CLIENT_ID="${SPOTIFY_CLIENT_ID:-}"
[[ -z "$CLIENT_ID" && -f firetv/spotify-client-id.txt ]] && CLIENT_ID="$(tr -d '[:space:]' < firetv/spotify-client-id.txt)"
[[ -z "$CLIENT_ID" ]] && echo "warning: no Spotify Client ID; the TV will say Spotify isn't set up" >&2

rm -rf "$OUT" && mkdir -p "$OUT"/{assets,gen,classes,dex,res-gen/values}

echo "==> Scene art (from the Mac app)"
[[ -x build/Vinyl.app/Contents/MacOS/Vinyl && build/Vinyl.app/Contents/MacOS/Vinyl -nt Sources/Scene/DeskPlates.swift \
   && build/Vinyl.app/Contents/MacOS/Vinyl -nt Sources/Scene/PlaceholderPlates.swift \
   && build/Vinyl.app/Contents/MacOS/Vinyl -nt Sources/App/VinylApp.swift ]] || scripts/build-app.sh
# Detailed turntable, at 1.6× so the zoomed-in "Turntable size" settings stay sharp.
export VINYL_DETAILED=1 VINYL_EXPORT_SCALE=1.6
VINYL_EXPORT_TV="$ROOT/$OUT/assets/scenes" build/Vinyl.app/Contents/MacOS/Vinyl
for theme in green wine gray; do
  VINYL_EXPORT_TV="$ROOT/$OUT/assets/scenes-$theme" VINYL_THEME=$theme build/Vinyl.app/Contents/MacOS/Vinyl
  # Record, label and sleeve don't change with the theme: keep one copy, in scenes/.
  rm -f "$OUT/assets/scenes-$theme"/{record,label,sleeve}.png
done
[[ -f "$OUT/assets/scenes/record.png" && -f "$OUT/assets/scenes-gray/stack0.png" ]] || { echo "scene export failed" >&2; exit 1; }

cat > "$OUT/res-gen/values/config.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<resources><string name="spotify_client_id" translatable="false">$CLIENT_ID</string></resources>
EOF

echo "==> Resources"
"$BT/aapt2" compile --dir firetv/res -o "$OUT/res.zip"
"$BT/aapt2" compile --dir "$OUT/res-gen" -o "$OUT/res-gen.zip"
"$BT/aapt2" link -o "$OUT/unsigned.apk" -I "$ANDROID_JAR" --manifest firetv/AndroidManifest.xml \
  --min-sdk-version 29 --target-sdk-version 30 -A "$OUT/assets" --java "$OUT/gen" \
  -0 png -0 jpg "$OUT/res.zip" "$OUT/res-gen.zip"

echo "==> Java"
javac -source 8 -target 8 -bootclasspath "$ANDROID_JAR:$BT/core-lambda-stubs.jar" -encoding UTF-8 -nowarn -Xlint:-options \
  -d "$OUT/classes" $(find firetv/src "$OUT/gen" -name '*.java')
"$BT/d8" --release --min-api 29 --lib "$ANDROID_JAR" --output "$OUT/dex" $(find "$OUT/classes" -name '*.class')

echo "==> Package and sign"
(cd "$OUT/dex" && zip -q -j ../unsigned.apk classes.dex)
"$BT/zipalign" -f -p 4 "$OUT/unsigned.apk" "$OUT/aligned.apk"
if [[ ! -f "$KEYSTORE" ]]; then
  # One local key, reused so `adb install -r` can update the app in place.
  mkdir -p "$(dirname "$KEYSTORE")"
  keytool -genkeypair -keystore "$KEYSTORE" -storepass vinyltv -keypass vinyltv -alias vinyl \
    -keyalg RSA -keysize 2048 -validity 10000 -dname "CN=Vinyl TV" >/dev/null 2>&1
fi
"$BT/apksigner" sign --ks "$KEYSTORE" --ks-pass pass:vinyltv --key-pass pass:vinyltv \
  --out "$OUT/Vinyl-tv.apk" "$OUT/aligned.apk"
rm -f "$OUT/unsigned.apk" "$OUT/aligned.apk" "$OUT"/Vinyl-tv.apk.idsig
echo "Built: $ROOT/$OUT/Vinyl-tv.apk ($(du -h "$OUT/Vinyl-tv.apk" | cut -f1))"

if [[ $INSTALL == 1 ]]; then
  if [[ -n "$TV" ]]; then "$ADB" connect "$TV" >/dev/null; DEV=(-s "$TV"); else DEV=(); fi
  [[ -n "$TV" && "$TV" != *:* ]] && DEV=(-s "$TV:5555")
  echo "==> Installing on ${TV:-the connected device}"
  "$ADB" "${DEV[@]}" install -r "$OUT/Vinyl-tv.apk"
  # Auto-open: open from the background, and see what's on screen (so it never interrupts a film).
  "$ADB" "${DEV[@]}" shell appops set app.vinyl.tv SYSTEM_ALERT_WINDOW allow
  "$ADB" "${DEV[@]}" shell appops set app.vinyl.tv GET_USAGE_STATS allow
  "$ADB" "${DEV[@]}" shell am start -n app.vinyl.tv/.MainActivity >/dev/null
fi
