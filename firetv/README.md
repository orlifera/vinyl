# Vinyl for Fire TV / Android TV

The Vinyl turntable, full screen on a TV. Vinyl doesn't touch the audio; every few seconds it
asks two places what's playing and shows whichever is playing:

- **Speakers on the home network** (UPnP/DLNA renderers, found automatically), such as the JBL
  Bar. They report the song for **AirPlay**, so **Apple Music from an iPhone** works with no
  sign-in. AirPlay doesn't hand over a usable cover, so Vinyl looks the album up in Apple's
  public iTunes catalogue.
- **Spotify** (optional): what's playing on the connected account, wherever it plays.

Not covered: AirPlay straight to the TV (its AirPlay receiver doesn't share the song with other
apps, and takes over the screen), and probably Bluetooth to the soundbar.

Same three scenes as the Mac app; their art is exported from the Mac app at build time.

☰ opens the settings: scene, size, colours, lyrics, paintings and more. Lyrics and paintings are
on by default. Lyrics sends the title, artist, album and length of each song to
[LRCLIB](https://lrclib.net); the paintings come from Wikidata and Wikimedia Commons.

## Opens by itself

A small background service watches the speakers. When AirPlay music starts:

- **TV in standby:** it switches the TV on and opens Vinyl. (Tested on a Panasonic with Fire TV
  built in and a JBL Bar 1000: the soundbar stays on AirPlay when the TV wakes.)
- **TV on, home screen or screensaver:** Vinyl comes to the front.
- **TV on, anything else** (live TV, a film): it leaves the screen alone.

It opens once per listening session: after Back, it stays closed until the music has stopped
for 2 minutes. The TV's own sound going to the soundbar is ignored (no song info).

This needs two permissions that only adb can grant; `--install` grants them:

```sh
adb shell appops set app.vinyl.tv SYSTEM_ALERT_WINDOW allow   # open from the background
adb shell appops set app.vinyl.tv GET_USAGE_STATS allow       # see what's on screen
```

Without them Vinyl still works when opened by hand. To keep the TV off when music starts,
there's a `wakeTv` preference (default on); it has no switch in the UI yet.

## Remote

| Button | Does |
|---|---|
| ◀ ▶ | Change scene (remembered) |
| OK | Show the song and artist again |
| ☰ (menu) | Settings, including connecting Spotify |
| Back | Close the Spotify panel, or quit |

## Connecting Spotify (optional)

Until someone closes it with Back, the TV shows a QR code at launch; ☰ brings it back. Scan it with a phone **on the same Wi-Fi**, then tap
**Agree** on Spotify's page. The TV remembers the account for up to 180 days (Spotify's limit
for new apps) or until access is removed at spotify.com → Account → Apps; then the QR code
comes back.

How it works: the QR code opens a small page served by the TV (`http://<tv>:8766/login?t=…`,
with a one-time token so only someone who can see the TV can start a sign-in). That
page sends the phone to Spotify. Spotify only redirects to https, so it returns to
[`site/spotify-callback.html`](../site/spotify-callback.html) on the landing site, which passes
the one-time code back to the TV over the home network. Sign-in uses PKCE: the code is useless
without a secret that never leaves the TV, and the app holds no client secret.

## Build and install

Needs macOS (the scene art comes from the Mac app) and the Android SDK (`build-tools`, a
`platforms/android-*`, `platform-tools`). No Gradle.

1. Create an app at [developer.spotify.com/dashboard](https://developer.spotify.com/dashboard):
   - Redirect URI: `https://vinyl-for-friends.netlify.app/spotify-callback.html`
   - API: **Web API**
   - In Development Mode the owner needs Spotify Premium, and only accounts added under
     **User Management** can sign in (up to 5).
2. Put its Client ID in `firetv/spotify-client-id.txt` (git-ignored), or export `SPOTIFY_CLIENT_ID`.
3. On the TV: Settings → My Fire TV (Dispositivo e software) → About, press OK on the device
   name 7 times. Then in Developer Options turn on **ADB debugging**.
4. Build and install:
   ```sh
   scripts/build-firetv.sh --install 192.168.1.35   # the TV's IP
   ```
   Accept the "Allow USB debugging?" prompt on the TV the first time.

The APK is signed with a local key (`~/.android/vinyl-tv.jks`, made on first build). Keep it, or
updates need an uninstall first. Sideloaded apps don't expire.

After installing, ADB debugging can be turned off again; Vinyl and its permissions stay.

**Uninstall:** Settings → Applications → Manage installed applications → Vinyl → Uninstall, or
`adb uninstall app.vinyl.tv`.

## Screen care

The TV stays awake while music plays and for 5 minutes after it pauses; then the TV's own
screensaver and sleep take over. The picture drifts a few pixels over ~10 minutes, and the
song caption fades after a few seconds, so nothing sits still on an OLED panel.

## Debugging

```sh
adb logcat -s Vinyl VinylSpotify VinylLogin VinylRenderers VinylWatch
```

Debuggable builds also accept a test cover (ignored in normal builds):
`adb shell am start -n app.vinyl.tv/.MainActivity --es demo_art https://…/cover.jpg --ez demo_playing true`
