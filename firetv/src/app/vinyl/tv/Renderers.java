package app.vinyl.tv;

import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.DatagramPacket;
import java.net.DatagramSocket;
import java.net.HttpURLConnection;
import java.net.InetAddress;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.HashMap;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Speakers on the home network that report what they're playing over UPnP (AVTransport):
 * soundbars like the JBL Bar, which show the song for AirPlay (Apple Music on an iPhone),
 * Spotify Connect and other sources. Blocking calls; run them off the main thread.
 */
final class Renderers {
    private static final String TAG = "VinylRenderers";
    private static final String AVT = "urn:schemas-upnp-org:service:AVTransport:1";
    private static final String RC = "urn:schemas-upnp-org:service:RenderingControl:1";
    private static final long DISCOVER_EVERY_MS = 5 * 60_000;

    static final class Renderer {
        final String name, controlUrl, baseUrl;
        /** RenderingControl (volume), or null. */
        final String volumeUrl;
        Renderer(String name, String controlUrl, String baseUrl, String volumeUrl) {
            this.name = name; this.controlUrl = controlUrl; this.baseUrl = baseUrl; this.volumeUrl = volumeUrl;
        }
    }

    /** Volume (0–100) of the speaker last polled, or -1 if unknown. */
    volatile int volume = -1;

    private List<Renderer> renderers = new ArrayList<>();
    private long lastDiscovery;
    /** "artist|album" → cover URL from the iTunes catalogue ("" = not found). */
    private final Map<String, String> coverCache = new HashMap<>();
    /** "artist|album" → when a lookup last failed on the network (retry after a minute). */
    private final Map<String, Long> coverFailed = new HashMap<>();

    /** What the first playing (else paused) renderer reports, or null. */
    Spotify.NowPlaying poll() {
        long now = System.currentTimeMillis();
        if (renderers.isEmpty() ? now - lastDiscovery > 30_000 : now - lastDiscovery > DISCOVER_EVERY_MS) discover();
        Spotify.NowPlaying paused = null;
        // The volume shown is the first speaker's (the one in the room, in practice).
        if (!renderers.isEmpty()) {
            Renderer r0 = renderers.get(0);
            try {
                String v = r0.volumeUrl == null ? null : tag(soap(r0.volumeUrl, RC, "GetVolume", "<Channel>Master</Channel>"), "CurrentVolume");
                volume = v == null ? -1 : Math.max(0, Math.min(100, Integer.parseInt(v.trim())));
            } catch (IOException | NumberFormatException e) {
                volume = -1;
            }
        }
        for (Renderer r : renderers) {
            try {
                Spotify.NowPlaying np = query(r);
                if (np == null) continue;
                if (np.playing) return np;
                if (paused == null) paused = np;
            } catch (IOException e) {
                Log.d(TAG, r.name + ": " + e.getMessage());
            }
        }
        return paused;
    }

    // MARK: - Discovery (SSDP)

    private void discover() {
        lastDiscovery = System.currentTimeMillis();
        Set<String> locations = new LinkedHashSet<>();   // only from the device that answered
        try (DatagramSocket s = new DatagramSocket()) {
            byte[] msg = ("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1900\r\nMAN: \"ssdp:discover\"\r\nMX: 2\r\n"
                    + "ST: " + AVT + "\r\n\r\n").getBytes(StandardCharsets.US_ASCII);
            InetAddress group = InetAddress.getByName("239.255.255.250");
            for (int i = 0; i < 2; i++) s.send(new DatagramPacket(msg, msg.length, group, 1900));
            byte[] buf = new byte[2048];
            // Devices answer after a random delay of up to MX (2 s); keep listening the whole window.
            long end = System.currentTimeMillis() + 3500;
            while (true) {
                long left = end - System.currentTimeMillis();
                if (left <= 0) break;
                s.setSoTimeout((int) left);
                DatagramPacket p = new DatagramPacket(buf, buf.length);
                try { s.receive(p); } catch (SocketTimeoutException e) { break; }
                String text = new String(p.getData(), 0, p.getLength(), StandardCharsets.UTF_8);
                for (String line : text.split("\r\n")) {
                    if (!line.toLowerCase(Locale.ROOT).startsWith("location:")) continue;
                    String loc = line.substring(9).trim();
                    try {
                        URL u = new URL(loc);
                        String from = p.getAddress().getHostAddress();
                        if ("http".equals(u.getProtocol()) && u.getHost().equals(from) && p.getAddress().isSiteLocalAddress())
                            locations.add(loc);
                    } catch (java.net.MalformedURLException ignored) { }
                }
            }
        } catch (IOException e) {
            Log.w(TAG, "discovery failed", e);
            return;
        }
        List<Renderer> found = new ArrayList<>();
        for (String loc : locations) {
            try {
                String xml = get(loc);
                String name = tag(xml, "friendlyName");
                // The AVTransport (now playing) and RenderingControl (volume) controlURLs.
                URL base = new URL(loc);
                String baseUrl = base.getProtocol() + "://" + base.getHost() + ":" + base.getPort();
                String control = null, volumeCtl = null;
                Matcher m = Pattern.compile("<service>(.*?)</service>", Pattern.DOTALL).matcher(xml);
                while (m.find()) {
                    String svc = m.group(1);
                    String ctrl = tag(svc, "controlURL");
                    if (ctrl == null || ctrl.contains("://")) continue;   // must be a path on the same device
                    String url = baseUrl + (ctrl.startsWith("/") ? "" : "/") + ctrl;
                    if (svc.contains(AVT) && control == null) control = url;
                    if (svc.contains(RC) && volumeCtl == null) volumeCtl = url;
                }
                if (control != null) found.add(new Renderer(name != null ? name : base.getHost(), control, baseUrl, volumeCtl));
            } catch (IOException e) {
                Log.w(TAG, "skip " + loc + ": " + e.getMessage());
            }
        }
        Log.i(TAG, "renderers: " + found.size());
        renderers = found;
    }

    // MARK: - Now playing

    private Spotify.NowPlaying query(Renderer r) throws IOException {
        String state = tag(soap(r.controlUrl, AVT, "GetTransportInfo", ""), "CurrentTransportState");
        boolean playing = "PLAYING".equals(state) || "TRANSITIONING".equals(state);
        if (!playing && !"PAUSED_PLAYBACK".equals(state)) return null;
        String pos = soap(r.controlUrl, AVT, "GetPositionInfo", "");
        long sampledAt = android.os.SystemClock.elapsedRealtime();
        String meta = tag(pos, "TrackMetaData");
        if (meta == null) return null;
        meta = unescape(meta);
        String title = unescape(tag(meta, "dc:title"));
        if (title == null || title.isEmpty()) return null;
        Spotify.NowPlaying np = new Spotify.NowPlaying();
        np.playing = playing;
        np.title = title;
        String artist = unescape(tag(meta, "upnp:artist"));
        if (artist == null || artist.isEmpty()) artist = unescape(tag(meta, "dc:creator"));
        np.artist = artist != null ? artist : "";
        String album = unescape(tag(meta, "upnp:album"));
        np.album = album != null ? album : "";
        np.trackKey = "upnp|" + np.title + "|" + np.artist + "|" + np.album;
        np.positionMs = hms(tag(pos, "RelTime"));
        np.durationMs = Math.max(0, hms(tag(pos, "TrackDuration")));
        if (np.durationMs == 0 && np.positionMs == 0) np.positionMs = -1;   // speaker doesn't know
        np.sampledAt = sampledAt;
        String art = unescape(tag(meta, "upnp:albumArtURI"));
        // AirPlay covers are only kept inside the speaker (a relative path it doesn't serve).
        np.artUrl = art != null && trustedArt(art, r) ? art : cover(np.title, np.artist, np.album);
        return np;
    }

    /** Cover URLs we'll fetch: the speaker itself, or the Spotify / Apple image CDNs over https. */
    private static boolean trustedArt(String url, Renderer r) {
        if (url.startsWith(r.baseUrl + "/")) return true;
        try {
            URL u = new URL(url);
            String h = u.getHost();
            return "https".equals(u.getProtocol()) && (h.equals("i.scdn.co") || h.endsWith(".mzstatic.com"));
        } catch (java.net.MalformedURLException e) {
            return false;
        }
    }

    /** Album cover from Apple's public iTunes catalogue, matched by song, artist and album. */
    private String cover(String title, String artist, String album) {
        String key = artist + "|" + album;
        synchronized (coverCache) {
            if (coverCache.containsKey(key)) { String c = coverCache.get(key); return c.isEmpty() ? null : c; }
        }
        Long failed = coverFailed.get(key);
        if (failed != null && System.currentTimeMillis() - failed < 60_000) return null;
        // The TV's own store first (Italian releases), then the US one.
        String country = Locale.getDefault().getCountry().toLowerCase(Locale.ROOT);
        String found = coverIn(country.isEmpty() ? "us" : country, title, artist, album);
        if (found == null) { coverFailed.put(key, System.currentTimeMillis()); return null; }
        if (found.isEmpty() && !country.equals("us") && !country.isEmpty()) {
            found = coverIn("us", title, artist, album);
            if (found == null) { coverFailed.put(key, System.currentTimeMillis()); return null; }
        }
        synchronized (coverCache) { coverCache.put(key, found); }
        return found.isEmpty() ? null : found;
    }

    /** Best matching cover URL in one store, "" if none matches, null on a network error. */
    private String coverIn(String country, String title, String artist, String album) {
        String found = "";
        try {
            String term = URLEncoder.encode(title + " " + artist, "UTF-8");
            JSONArray results = new JSONObject(get("https://itunes.apple.com/search?entity=song&limit=25&country="
                    + country + "&term=" + term)).optJSONArray("results");
            int best = 0;
            String wantArtist = norm(artist), wantAlbum = norm(album), wantTitle = norm(title);
            for (int i = 0; results != null && i < results.length(); i++) {
                JSONObject r = results.getJSONObject(i);
                int score = 0;
                String a = norm(r.optString("artistName")), c = norm(r.optString("collectionName"));
                if (!wantArtist.isEmpty() && !a.isEmpty() && (a.contains(wantArtist) || wantArtist.contains(a))) score += 4;
                if (!wantAlbum.isEmpty() && c.equals(wantAlbum)) score += 8;
                else if (!wantAlbum.isEmpty() && !c.isEmpty() && (c.contains(wantAlbum) || wantAlbum.contains(c))) score += 3;
                boolean titleMatch = norm(r.optString("trackName")).equals(wantTitle);
                if (titleMatch) score += 2;
                // The artist alone isn't enough: it could be another album's cover.
                boolean albumMatch = score >= 7;   // artist + (album contains or equals)
                if (score > best && (albumMatch || (titleMatch && score >= 6))) {
                    best = score;
                    found = r.optString("artworkUrl100", "").replace("100x100bb", "600x600bb");
                }
            }
        } catch (IOException | org.json.JSONException e) {
            Log.w(TAG, "cover lookup: " + e.getMessage());
            return null;
        }
        return found;
    }

    /** "0:03:16" or "00:03:16.250" → ms; -1 if missing or "NOT_IMPLEMENTED". */
    private static long hms(String s) {
        if (s == null) return -1;
        String[] p = s.trim().split(":");
        if (p.length != 3) return -1;
        try {
            return Math.round((Integer.parseInt(p[0]) * 3600 + Integer.parseInt(p[1]) * 60 + Double.parseDouble(p[2])) * 1000);
        } catch (NumberFormatException e) {
            return -1;
        }
    }

    /** Lowercase, without "(Deluxe Edition)"-style suffixes and punctuation. */
    private static String norm(String s) {
        return s.toLowerCase(Locale.ROOT).replaceAll("[\\(\\[].*?[\\)\\]]", " ")
                .replaceAll("[^\\p{L}\\p{N}]+", " ").trim();
    }

    // MARK: - HTTP / SOAP

    private static String soap(String controlUrl, String service, String action, String args) throws IOException {
        String body = "<?xml version=\"1.0\" encoding=\"utf-8\"?><s:Envelope xmlns:s=\"http://schemas.xmlsoap.org/soap/envelope/\""
                + " s:encodingStyle=\"http://schemas.xmlsoap.org/soap/encoding/\"><s:Body><u:" + action
                + " xmlns:u=\"" + service + "\"><InstanceID>0</InstanceID>" + args + "</u:" + action + "></s:Body></s:Envelope>";
        HttpURLConnection c = (HttpURLConnection) new URL(controlUrl).openConnection();
        c.setConnectTimeout(3000);
        c.setReadTimeout(3000);
        c.setRequestMethod("POST");
        c.setDoOutput(true);
        c.setRequestProperty("Content-Type", "text/xml; charset=\"utf-8\"");
        c.setRequestProperty("SOAPACTION", "\"" + service + "#" + action + "\"");
        try (OutputStream o = c.getOutputStream()) { o.write(body.getBytes(StandardCharsets.UTF_8)); }
        if (c.getResponseCode() != 200) throw new IOException(action + " HTTP " + c.getResponseCode());
        return read(c.getInputStream());
    }

    private static String get(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(4000);
        c.setReadTimeout(4000);
        if (c.getResponseCode() != 200) throw new IOException("HTTP " + c.getResponseCode());
        return read(c.getInputStream());
    }

    private static String read(InputStream in) throws IOException {
        try (InputStream i = in) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = i.read(buf)) > 0) {
                out.write(buf, 0, n);
                if (out.size() > 1_000_000) throw new IOException("response too large");
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static String tag(String xml, String name) {
        if (xml == null) return null;
        Matcher m = Pattern.compile("<" + Pattern.quote(name) + "(?:\\s[^>]*)?>(.*?)</" + Pattern.quote(name) + ">",
                Pattern.DOTALL).matcher(xml);
        return m.find() ? m.group(1).trim() : null;
    }

    private static String unescape(String s) {
        if (s == null) return null;
        return s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'")
                .replace("&#39;", "'").replace("&amp;", "&");
    }
}
