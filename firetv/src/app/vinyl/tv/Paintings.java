package app.vinyl.tv;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Deque;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Random;

/**
 * Public-domain paintings by Van Gogh, Monet and Klimt, fetched on demand: the list comes from
 * Wikidata (paintings with a Wikimedia Commons image, nudes excluded by their tags), refreshed
 * monthly; images come from Commons and the last few are kept on disk for when the internet is
 * down. Blocking; call off the main thread.
 */
final class Paintings {
    private static final String TAG = "VinylPaintings";
    private static final String UA = "VinylTV/1.0 (personal TV app)";
    private static final long LIST_MAX_AGE_MS = 30L * 24 * 60 * 60_000;
    /** Paintings kept on disk; the 30 s rotation draws from these. */
    private static final int KEEP_IMAGES = 150;
    /** Download a new painting at most this often (Wikimedia asks clients to go easy). */
    private static final long DOWNLOAD_EVERY_MS = 4 * 60_000;
    /** Until the pool has this many, download whenever asked. */
    private static final int MIN_POOL = 8;

    /** Wikidata ids → display names. */
    private static final Map<String, String> ARTISTS = new LinkedHashMap<>();
    static {
        ARTISTS.put("Q5582", "Vincent van Gogh");
        ARTISTS.put("Q296", "Claude Monet");
        ARTISTS.put("Q34661", "Gustav Klimt");
    }

    // Paintings (instance of Q3305213) by the artists, with an image, not tagged as nudes
    // (depicts / genre: nude, nudity, female nude, erotic art).
    private static final String QUERY = "SELECT ?item ?creator ?image ?title WHERE { "
            + "VALUES ?creator { wd:Q5582 wd:Q296 wd:Q34661 } "
            + "?item wdt:P31 wd:Q3305213; wdt:P170 ?creator; wdt:P18 ?image. "
            + "OPTIONAL { ?item rdfs:label ?title. FILTER(LANG(?title)=\"en\") } "
            + "FILTER NOT EXISTS { ?item wdt:P180|wdt:P136 ?d. VALUES ?d { wd:Q40446 wd:Q11411 wd:Q3376480 wd:Q1062579 wd:Q170737 } } }";

    static final class Painting {
        final String title, artist, file;
        Painting(String title, String artist, String file) { this.title = title; this.artist = artist; this.file = file; }
        String caption() { return (title.isEmpty() ? "Untitled" : title) + "  ·  " + artist; }
    }

    private final File listFile, dir;
    private final Map<String, List<Painting>> byArtist = new LinkedHashMap<>();
    private final Deque<String> recent = new ArrayDeque<>();
    private final Deque<String> recentShown = new ArrayDeque<>();
    private final Random rng = new Random();
    private long lastDownload;
    private long backoffUntil;

    Paintings(Context c) {
        listFile = new File(c.getFilesDir(), "paintings.json");
        dir = new File(c.getCacheDir(), "paintings");
        //noinspection ResultOfMethodCallIgnored
        dir.mkdirs();
    }

    /**
     * Next painting and its image: usually one already on disk; a new download every few minutes
     * (and right away until there are a few). Null if none can be had.
     */
    synchronized Object[] next() {
        long now = System.currentTimeMillis();
        int pool = poolSize();
        boolean download = now >= backoffUntil && (pool < MIN_POOL || now - lastDownload >= DOWNLOAD_EVERY_MS);
        if (download) {
            loadList();
            for (int attempt = 0; attempt < 2; attempt++) {
                Painting p = pick();
                if (p == null) break;
                Bitmap b = image(p);
                if (b != null) { lastDownload = now; return new Object[]{p, b}; }
            }
            backoffUntil = now + 10 * 60_000;   // failing (offline / throttled): stick to the pool for a while
        }
        return cachedFallback();
    }

    private int poolSize() {
        File[] files = dir.listFiles((d, n) -> n.endsWith(".jpg"));
        return files == null ? 0 : files.length;
    }

    private void loadList() {
        if (!byArtist.isEmpty() && listFile.lastModified() > System.currentTimeMillis() - LIST_MAX_AGE_MS) return;
        String json = null;
        boolean fresh = listFile.exists() && listFile.lastModified() > System.currentTimeMillis() - LIST_MAX_AGE_MS;
        if (!fresh) {
            try {
                json = get("https://query.wikidata.org/sparql?format=json&query=" + URLEncoder.encode(QUERY, "UTF-8"),
                        "application/sparql-results+json", 8_000_000);
                try (FileOutputStream out = new FileOutputStream(listFile)) { out.write(json.getBytes(StandardCharsets.UTF_8)); }
            } catch (IOException e) {
                Log.w(TAG, "list: " + e.getMessage());
            }
        }
        if (json == null && listFile.exists()) {
            try { json = new String(java.nio.file.Files.readAllBytes(listFile.toPath()), StandardCharsets.UTF_8); }
            catch (IOException e) { Log.w(TAG, "cached list: " + e.getMessage()); }
        }
        if (json == null) return;
        try {
            JSONArray rows = new JSONObject(json).getJSONObject("results").getJSONArray("bindings");
            byArtist.clear();
            for (int i = 0; i < rows.length(); i++) {
                JSONObject r = rows.getJSONObject(i);
                String creator = r.getJSONObject("creator").getString("value");
                String artist = ARTISTS.get(creator.substring(creator.lastIndexOf('/') + 1));
                String image = r.getJSONObject("image").getString("value");
                if (artist == null || !image.contains("Special:FilePath/")) continue;
                String file = image.substring(image.indexOf("Special:FilePath/") + 17);
                String lower = file.toLowerCase(java.util.Locale.ROOT);
                if (!(lower.endsWith(".jpg") || lower.endsWith(".jpeg") || lower.endsWith(".png"))) continue;
                String title = r.has("title") ? r.getJSONObject("title").getString("value") : "";
                List<Painting> l = byArtist.get(artist);
                if (l == null) byArtist.put(artist, l = new ArrayList<>());
                l.add(new Painting(title, artist, file));
            }
            Log.i(TAG, "paintings: " + rows.length());
        } catch (org.json.JSONException | RuntimeException e) {
            Log.w(TAG, "bad list", e);
        }
    }

    /** An artist at random (so Klimt comes up as often as Monet), then one of their paintings. */
    private Painting pick() {
        if (byArtist.isEmpty()) return null;
        List<String> artists = new ArrayList<>(byArtist.keySet());
        for (int i = 0; i < 10; i++) {
            List<Painting> l = byArtist.get(artists.get(rng.nextInt(artists.size())));
            Painting p = l.get(rng.nextInt(l.size()));
            if (!recent.contains(p.file)) {
                recent.addLast(p.file);
                while (recent.size() > 40) recent.removeFirst();
                return p;
            }
        }
        return null;
    }

    private Bitmap image(Painting p) {
        File f = new File(dir, hash(p.file) + ".jpg");
        if (!f.exists()) {
            try {
                byte[] data = getBytes("https://commons.wikimedia.org/wiki/Special:FilePath/" + p.file + "?width=1200", 6_000_000);
                try (FileOutputStream out = new FileOutputStream(f)) { out.write(data); }
                new File(dir, hash(p.file) + ".txt").delete();
                try (FileOutputStream out = new FileOutputStream(new File(dir, hash(p.file) + ".txt"))) {
                    out.write(p.caption().getBytes(StandardCharsets.UTF_8));
                }
                trimCache();
            } catch (IOException e) {
                Log.w(TAG, "image " + p.file + ": " + e.getMessage());
                return null;
            }
        }
        return decode(f);
    }

    /** A painting already on disk, not one of the last few shown. */
    private Object[] cachedFallback() {
        File[] files = dir.listFiles((d, n) -> n.endsWith(".jpg"));
        if (files == null || files.length == 0) return null;
        File f = files[rng.nextInt(files.length)];
        for (int i = 0; i < 8 && files.length > 1 && recentShown.contains(f.getName()); i++) f = files[rng.nextInt(files.length)];
        recentShown.addLast(f.getName());
        while (recentShown.size() > Math.min(20, files.length / 2)) recentShown.removeFirst();
        Bitmap b = decode(f);
        if (b == null) return null;
        String caption = "";
        try { caption = new String(java.nio.file.Files.readAllBytes(new File(dir, f.getName().replace(".jpg", ".txt")).toPath()), StandardCharsets.UTF_8); }
        catch (IOException ignored) { }
        int dot = caption.indexOf("  ·  ");
        Painting p = dot > 0 ? new Painting(caption.substring(0, dot), caption.substring(dot + 5), f.getName())
                             : new Painting("", "", f.getName());
        return new Object[]{p, b};
    }

    private void trimCache() {
        File[] files = dir.listFiles((d, n) -> n.endsWith(".jpg"));
        if (files == null || files.length <= KEEP_IMAGES) return;
        java.util.Arrays.sort(files, (a, b) -> Long.compare(a.lastModified(), b.lastModified()));
        for (int i = 0; i < files.length - KEEP_IMAGES; i++) {
            //noinspection ResultOfMethodCallIgnored
            files[i].delete();
            //noinspection ResultOfMethodCallIgnored
            new File(dir, files[i].getName().replace(".jpg", ".txt")).delete();
        }
    }

    private static Bitmap decode(File f) {
        BitmapFactory.Options o = new BitmapFactory.Options();
        o.inJustDecodeBounds = true;
        BitmapFactory.decodeFile(f.getPath(), o);
        if (o.outWidth <= 0 || o.outHeight <= 0) { f.delete(); return null; }
        // Very tall or wide images aren't paintings we can frame nicely.
        float a = o.outWidth / (float) o.outHeight;
        if (a < 0.35f || a > 3f) return null;
        o.inJustDecodeBounds = false;
        o.inSampleSize = 1;
        while (Math.max(o.outWidth, o.outHeight) / o.inSampleSize > 1400) o.inSampleSize *= 2;
        return BitmapFactory.decodeFile(f.getPath(), o);
    }

    private static String get(String url, String accept, int max) throws IOException {
        HttpURLConnection c = open(url);
        c.setRequestProperty("Accept", accept);
        return new String(read(c, max), StandardCharsets.UTF_8);
    }

    private static byte[] getBytes(String url, int max) throws IOException {
        return read(open(url), max);
    }

    private static HttpURLConnection open(String url) throws IOException {
        HttpURLConnection c = (HttpURLConnection) new URL(url).openConnection();
        c.setConnectTimeout(10_000);
        c.setReadTimeout(60_000);
        c.setRequestProperty("User-Agent", UA);
        c.setInstanceFollowRedirects(true);
        return c;
    }

    private static byte[] read(HttpURLConnection c, int max) throws IOException {
        int code = c.getResponseCode();
        if (code != 200) throw new IOException("HTTP " + code);   // 429 → next() backs off
        try (InputStream in = c.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[16384];
            int n;
            while ((n = in.read(buf)) > 0) {
                out.write(buf, 0, n);
                if (out.size() > max) throw new IOException("too large");
            }
            return out.toByteArray();
        }
    }

    private static String hash(String s) {
        try {
            byte[] d = MessageDigest.getInstance("SHA-1").digest(s.getBytes(StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 10; i++) sb.append(String.format("%02x", d[i]));
            return sb.toString();
        } catch (Exception e) {
            return Integer.toHexString(s.hashCode());
        }
    }
}
