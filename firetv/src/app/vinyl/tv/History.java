package app.vinyl.tv;

import android.content.Context;
import android.content.SharedPreferences;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.util.Log;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.List;

/** Albums that have played, most recent first, with their covers kept on disk for the wall. */
final class History {
    private static final String TAG = "VinylHistory";
    private static final int MAX = 60;
    private static final int COVER_PX = 360;

    private final SharedPreferences prefs;
    private final File dir;

    History(Context c) {
        prefs = c.getSharedPreferences("history", Context.MODE_PRIVATE);
        dir = new File(c.getFilesDir(), "covers");
        //noinspection ResultOfMethodCallIgnored
        dir.mkdirs();
    }

    /** Records an album (once per cover). Call off the main thread. */
    synchronized void add(Spotify.NowPlaying np, Bitmap art) {
        if (np.artUrl == null || art == null) return;
        String id = hash(np.artUrl);
        File f = new File(dir, id + ".jpg");
        try {
            if (!f.exists()) {
                // Center-crop to a square: covers are square, and odd shapes can't blow up the size.
                int side = Math.min(art.getWidth(), art.getHeight());
                if (side < 16) return;
                Bitmap square = Bitmap.createBitmap(art, (art.getWidth() - side) / 2, (art.getHeight() - side) / 2, side, side);
                Bitmap small = Bitmap.createScaledBitmap(square, COVER_PX, COVER_PX, true);
                try (FileOutputStream out = new FileOutputStream(f)) { small.compress(Bitmap.CompressFormat.JPEG, 88, out); }
            }
            JSONArray old = list();
            JSONArray now = new JSONArray();
            JSONObject e = new JSONObject().put("id", id).put("album", np.album).put("artist", np.artist)
                    .put("at", System.currentTimeMillis());
            now.put(e);
            for (int i = 0; i < old.length() && now.length() < MAX; i++) {
                JSONObject o = old.getJSONObject(i);
                if (!o.getString("id").equals(id)) now.put(o);
            }
            // Covers that fell off the end.
            for (int i = 0; i < old.length(); i++) {
                String oid = old.getJSONObject(i).getString("id");
                boolean kept = false;
                for (int j = 0; j < now.length(); j++) kept |= now.getJSONObject(j).getString("id").equals(oid);
                //noinspection ResultOfMethodCallIgnored
                if (!kept) new File(dir, oid + ".jpg").delete();
            }
            prefs.edit().putString("albums", now.toString()).apply();
        } catch (IOException | JSONException | RuntimeException | OutOfMemoryError e) {
            Log.w(TAG, "history", e);
        }
    }

    synchronized int size() { return list().length(); }

    /** Up to `max` covers, most recent first. Call off the main thread. */
    synchronized List<Bitmap> covers(int max) {
        List<Bitmap> out = new ArrayList<>();
        JSONArray a = list();
        for (int i = 0; i < a.length() && out.size() < max; i++) {
            try {
                Bitmap b = BitmapFactory.decodeFile(new File(dir, a.getJSONObject(i).getString("id") + ".jpg").getPath());
                if (b != null) out.add(b);
            } catch (JSONException ignored) { }
        }
        return out;
    }

    private JSONArray list() {
        try { return new JSONArray(prefs.getString("albums", "[]")); }
        catch (JSONException e) { return new JSONArray(); }
    }

    private static String hash(String s) {
        try {
            byte[] d = MessageDigest.getInstance("SHA-1").digest(s.getBytes("UTF-8"));
            StringBuilder sb = new StringBuilder();
            for (int i = 0; i < 10; i++) sb.append(String.format("%02x", d[i]));
            return sb.toString();
        } catch (Exception e) {
            return Integer.toHexString(s.hashCode());
        }
    }
}
