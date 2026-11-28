package app.vinyl.tv;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.net.Uri;
import android.util.Base64;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.SecureRandom;

/**
 * Spotify Web API: sign-in (Authorization Code with PKCE, no client secret) and
 * "what's playing on this account". Blocking calls; run them off the main thread.
 *
 * The refresh token is kept in the app's private storage. Spotify may rotate it on
 * refresh, so every new one replaces the old.
 */
final class Spotify {
    static final String REDIRECT_URI = "https://vinyl-for-friends.netlify.app/spotify-callback.html";
    private static final String SCOPES = "user-read-currently-playing user-read-playback-state";
    private static final String TAG = "VinylSpotify";

    /** What's playing. `trackKey` changes per track, `artUrl` per album. */
    static final class NowPlaying {
        String trackKey = "", title = "", artist = "", album = "", artUrl;
        boolean playing;
        /** Position when sampled (-1 unknown), track length (0 unknown), and when it was sampled. */
        long positionMs = -1, durationMs;
        long sampledAt = android.os.SystemClock.elapsedRealtime();

        /** Position now, moving on while playing. -1 if unknown. */
        long positionNow() {
            if (positionMs < 0) return -1;
            long p = positionMs + (playing ? android.os.SystemClock.elapsedRealtime() - sampledAt : 0);
            return durationMs > 0 ? Math.min(p, durationMs) : p;
        }
    }

    static final class AuthException extends IOException {
        AuthException(String m) { super(m); }
    }

    private final SharedPreferences prefs;
    private final String clientId;
    private final SecureRandom random = new SecureRandom();
    private String accessToken;
    private long accessExpiry;
    private String pendingVerifier, pendingNonce;
    /** Seconds to back off after a 429. */
    volatile int retryAfter;

    Spotify(Context c, String clientId) {
        prefs = c.getSharedPreferences("spotify", Context.MODE_PRIVATE);
        this.clientId = clientId;
    }

    boolean hasClientId() { return clientId != null && !clientId.isEmpty(); }

    boolean isLinked() { return prefs.getString("refresh", null) != null; }

    void unlink() {
        prefs.edit().clear().apply();
        accessToken = null;
    }

    // MARK: - Sign-in

    /** Spotify's consent page, for a fresh PKCE verifier. `tvAddress` is "ip:port" of LoginServer. */
    synchronized String authorizeUrl(String tvAddress) {
        pendingVerifier = randomString(64);
        pendingNonce = randomString(16);
        return "https://accounts.spotify.com/authorize?response_type=code"
                + "&client_id=" + enc(clientId)
                + "&scope=" + enc(SCOPES)
                + "&redirect_uri=" + enc(REDIRECT_URI)
                + "&code_challenge_method=S256"
                + "&code_challenge=" + challenge(pendingVerifier)
                + "&state=" + enc(pendingNonce + "~" + tvAddress);
    }

    /** Finishes sign-in with the code Spotify sent back via the callback page. */
    synchronized void completeLogin(String code, String state) throws IOException {
        if (pendingVerifier == null || state == null || !state.startsWith(pendingNonce + "~"))
            throw new AuthException("This sign-in link is out of date. Scan the QR code on the TV again.");
        String verifier = pendingVerifier;
        pendingVerifier = null;
        JSONObject r = tokenRequest("grant_type=authorization_code&code=" + enc(code)
                + "&redirect_uri=" + enc(REDIRECT_URI) + "&client_id=" + enc(clientId)
                + "&code_verifier=" + enc(verifier));
        storeTokens(r);
    }

    private synchronized String token() throws IOException {
        if (accessToken != null && System.currentTimeMillis() < accessExpiry - 60_000) return accessToken;
        String refresh = prefs.getString("refresh", null);
        if (refresh == null) throw new AuthException("not linked");
        JSONObject r = tokenRequest("grant_type=refresh_token&refresh_token=" + enc(refresh)
                + "&client_id=" + enc(clientId));
        storeTokens(r);
        return accessToken;
    }

    private void storeTokens(JSONObject r) throws IOException {
        try {
            accessToken = r.getString("access_token");
            accessExpiry = System.currentTimeMillis() + r.optLong("expires_in", 3600) * 1000;
            String refresh = r.optString("refresh_token", "");
            if (!refresh.isEmpty()) prefs.edit().putString("refresh", refresh).apply();
        } catch (org.json.JSONException e) {
            throw new IOException("bad token response", e);
        }
    }

    private JSONObject tokenRequest(String body) throws IOException {
        HttpURLConnection c = open("https://accounts.spotify.com/api/token");
        c.setRequestMethod("POST");
        c.setDoOutput(true);
        c.setRequestProperty("Content-Type", "application/x-www-form-urlencoded");
        try (OutputStream o = c.getOutputStream()) { o.write(body.getBytes(StandardCharsets.UTF_8)); }
        int code = c.getResponseCode();
        String text = read(code < 400 ? c.getInputStream() : c.getErrorStream());
        if (code == 400 || code == 401) {
            // invalid_grant: the user revoked access, or the token is gone. Ask to link again.
            Log.w(TAG, "token " + code + ": " + text);
            if (text.contains("invalid_grant")) unlink();
            throw new AuthException("Spotify sign-in was refused (" + code + ")");
        }
        if (code >= 300) throw new IOException("token HTTP " + code);
        try { return new JSONObject(text); } catch (org.json.JSONException e) { throw new IOException(e); }
    }

    // MARK: - Now playing

    /** Null when nothing is playing or paused on the account. */
    NowPlaying currentlyPlaying() throws IOException {
        HttpURLConnection c = open("https://api.spotify.com/v1/me/player/currently-playing?additional_types=episode");
        c.setRequestProperty("Authorization", "Bearer " + token());
        int code = c.getResponseCode();
        if (code == 204) return null;
        if (code == 401) { accessToken = null; throw new IOException("401, will refresh"); }
        if (code == 429) {
            String ra = c.getHeaderField("Retry-After");
            retryAfter = ra != null ? Integer.parseInt(ra.trim()) : 30;
            throw new IOException("rate limited " + retryAfter + "s");
        }
        if (code == 403) throw new AuthException("Spotify refused access (403). Is this account allowed in the developer app?");
        if (code >= 300) throw new IOException("HTTP " + code);
        String text = read(c.getInputStream());
        try {
            JSONObject o = new JSONObject(text);
            JSONObject item = o.optJSONObject("item");
            if (item == null) return null;
            NowPlaying np = new NowPlaying();
            np.playing = o.optBoolean("is_playing");
            np.positionMs = o.optLong("progress_ms", -1);
            np.durationMs = item.optLong("duration_ms", 0);
            np.title = item.optString("name");
            JSONObject album = item.optJSONObject("album");
            JSONArray images;
            if (album != null) {
                np.album = album.optString("name");
                JSONArray artists = item.optJSONArray("artists");
                StringBuilder sb = new StringBuilder();
                for (int i = 0; artists != null && i < artists.length(); i++) {
                    if (i > 0) sb.append(", ");
                    sb.append(artists.getJSONObject(i).optString("name"));
                }
                np.artist = sb.toString();
                images = album.optJSONArray("images");
            } else {
                // Podcast episode.
                JSONObject show = item.optJSONObject("show");
                np.album = show != null ? show.optString("name") : "";
                np.artist = show != null ? show.optString("publisher") : "";
                images = item.optJSONArray("images");
            }
            if (images != null && images.length() > 0) np.artUrl = images.getJSONObject(0).optString("url", null);
            np.trackKey = item.optString("id", np.title + "|" + np.artist);
            return np;
        } catch (org.json.JSONException e) {
            throw new IOException("bad now-playing response", e);
        }
    }

    static Bitmap downloadImage(String url) throws IOException {
        HttpURLConnection c = open(url);
        if (c.getResponseCode() != 200) throw new IOException("art HTTP " + c.getResponseCode());
        byte[] data;
        try (InputStream in = c.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                if (out.size() > 8_000_000) throw new IOException("art too large");
            }
            data = out.toByteArray();
        }
        // Check the dimensions first; downsample anything bigger than ~1200 px.
        BitmapFactory.Options o = new BitmapFactory.Options();
        o.inJustDecodeBounds = true;
        BitmapFactory.decodeByteArray(data, 0, data.length, o);
        if (o.outWidth <= 0 || o.outHeight <= 0) throw new IOException("couldn't decode art");
        o.inJustDecodeBounds = false;
        o.inSampleSize = 1;
        while (Math.max(o.outWidth, o.outHeight) / o.inSampleSize > 1200) o.inSampleSize *= 2;
        Bitmap b = BitmapFactory.decodeByteArray(data, 0, data.length, o);
        if (b == null) throw new IOException("couldn't decode art");
        return b;
    }

    // MARK: - Helpers

    private static HttpURLConnection open(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(8000);
        c.setReadTimeout(8000);
        return c;
    }

    private static String read(InputStream in) throws IOException {
        if (in == null) return "";
        try (InputStream i = in) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = i.read(buf)) > 0) out.write(buf, 0, n);
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static String enc(String s) {
        try { return URLEncoder.encode(s, "UTF-8").replace("+", "%20"); }
        catch (java.io.UnsupportedEncodingException e) { throw new RuntimeException(e); }
    }

    private String randomString(int bytes) {
        byte[] b = new byte[bytes];
        random.nextBytes(b);
        return Base64.encodeToString(b, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
    }

    private static String challenge(String verifier) {
        try {
            byte[] h = MessageDigest.getInstance("SHA-256").digest(verifier.getBytes(StandardCharsets.US_ASCII));
            return Base64.encodeToString(h, Base64.URL_SAFE | Base64.NO_PADDING | Base64.NO_WRAP);
        } catch (java.security.NoSuchAlgorithmException e) {
            throw new RuntimeException(e);
        }
    }

    static String query(String uri, String key) {
        return Uri.parse(uri).getQueryParameter(key);
    }
}
