package app.vinyl.tv;

import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * Time-synced lyrics from LRCLIB (lrclib.net), a free public lyrics database. Only synced
 * lyrics are used: without timings there's nothing sensible to show line by line.
 * Blocking; call off the main thread.
 */
final class Lyrics {
    private static final String TAG = "VinylLyrics";
    private static final Pattern LINE = Pattern.compile("\\[(\\d{1,3}):(\\d{1,2})(?:[.:](\\d{1,3}))?\\](.*)");

    static final class Line {
        final long atMs;
        final String text;
        Line(long atMs, String text) { this.atMs = atMs; this.text = text; }
    }

    /** trackKey → lines (empty list = no synced lyrics). */
    private final Map<String, List<Line>> cache = new LinkedHashMap<String, List<Line>>(16, 0.75f, true) {
        @Override protected boolean removeEldestEntry(Map.Entry<String, List<Line>> e) { return size() > 30; }
    };

    /** Synced lines for the track, an empty list if there are none, or null on a network error. */
    List<Line> get(Spotify.NowPlaying np) {
        synchronized (cache) {
            List<Line> c = cache.get(np.trackKey);
            if (c != null) return c;
        }
        List<Line> lines;
        try {
            lines = fetch(np);
        } catch (IOException | org.json.JSONException e) {
            Log.w(TAG, "lyrics: " + e.getMessage());
            return null;
        } catch (RuntimeException e) {
            Log.w(TAG, "bad lyrics data", e);
            lines = java.util.Collections.emptyList();
        }
        synchronized (cache) { cache.put(np.trackKey, lines); }
        return lines;
    }

    private List<Line> fetch(Spotify.NowPlaying np) throws IOException, org.json.JSONException {
        String artist = np.artist.split(",")[0].trim();
        String title = np.title.replaceAll("\\s*[-–]\\s*(Remaster(ed)?|Live|Remix|Mono|Stereo).*$", "")
                .replaceAll("\\s*[\\(\\[](feat|with|ft)\\.?[^\\)\\]]*[\\)\\]]", "").trim();
        // Exact lookup first (best with the duration), then a search.
        StringBuilder q = new StringBuilder("https://lrclib.net/api/get?artist_name=").append(enc(artist))
                .append("&track_name=").append(enc(title));
        if (!np.album.isEmpty()) q.append("&album_name=").append(enc(np.album));
        if (np.durationMs > 0) q.append("&duration=").append(Math.round(np.durationMs / 1000.0));
        String body = get(q.toString());
        if (body != null) {
            List<Line> l = parse(new JSONObject(body).optString("syncedLyrics", ""));
            if (!l.isEmpty()) return l;
        }
        body = get("https://lrclib.net/api/search?track_name=" + enc(title) + "&artist_name=" + enc(artist));
        if (body == null) return Collections.emptyList();
        JSONArray results = new JSONArray(body);
        for (int i = 0; i < results.length(); i++) {
            JSONObject r = results.getJSONObject(i);
            double dur = r.optDouble("duration", 0);
            // Wrong-version lyrics drift badly; require a close duration when we know it.
            if (np.durationMs > 0 && dur > 0 && Math.abs(dur * 1000 - np.durationMs) > 4000) continue;
            List<Line> l = parse(r.optString("syncedLyrics", ""));
            if (!l.isEmpty()) return l;
        }
        return Collections.emptyList();
    }

    static List<Line> parse(String lrc) {
        List<Line> out = new ArrayList<>();
        if (lrc == null) return out;
        for (String raw : lrc.split("\n")) {
            Matcher m = LINE.matcher(raw.trim());
            if (!m.matches()) continue;   // digit counts are capped, so the parses below can't overflow
            long ms = Long.parseLong(m.group(1)) * 60_000 + Long.parseLong(m.group(2)) * 1000;
            if (m.group(3) != null) {
                String f = m.group(3);
                ms += f.length() == 2 ? Long.parseLong(f) * 10 : f.length() == 3 ? Long.parseLong(f) : 0;
            }
            out.add(new Line(ms, m.group(4).trim()));
        }
        Collections.sort(out, (a, b) -> Long.compare(a.atMs, b.atMs));
        return out;
    }

    /** Index of the line playing at `ms`, or -1 before the first. */
    static int indexAt(List<Line> lines, long ms) {
        int idx = -1;
        for (int i = 0; i < lines.size(); i++) {
            if (lines.get(i).atMs <= ms) idx = i; else break;
        }
        return idx;
    }

    private static String get(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(6000);
        c.setReadTimeout(8000);
        c.setRequestProperty("User-Agent", "Vinyl TV 1.0");
        int code = c.getResponseCode();
        if (code == 404) return null;
        if (code != 200) throw new IOException("HTTP " + code);
        try (InputStream in = c.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                if (out.size() > 2_000_000) throw new IOException("response too large");
            }
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }

    private static String enc(String s) {
        try { return URLEncoder.encode(s, "UTF-8"); } catch (java.io.UnsupportedEncodingException e) { throw new RuntimeException(e); }
    }
}
