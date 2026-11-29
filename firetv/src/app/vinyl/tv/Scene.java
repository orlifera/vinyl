package app.vinyl.tv;

import android.content.res.AssetManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.BlendMode;
import android.graphics.Color;
import android.graphics.PointF;
import android.graphics.RectF;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/**
 * One scene's static art and geometry, as exported by the Mac app (VINYL_EXPORT_TV):
 * assets/scenes/&lt;id&gt;/{scene.json, plates.json, *.png, background.jpg} plus shared images.
 * Coordinates are plate points (1920 wide), y down, like the Windows port.
 */
final class Scene {
    static final String[] IDS = {"listening-room", "after-hours", "turntable"};
    static final String[] NAMES = {"Listening Room", "After Hours", "Turntable"};

    static final class Plate {
        final Bitmap image;
        final RectF rect;
        Plate(Bitmap image, RectF rect) { this.image = image; this.rect = rect; }
    }

    static final class Quad {
        final PointF[] corners;   // TL, TR, BR, BL
        final boolean shadow;
        final float gloss, falloff;
        Quad(PointF[] corners, boolean shadow, float gloss, float falloff) {
            this.corners = corners; this.shadow = shadow; this.gloss = gloss; this.falloff = falloff;
        }
    }

    final String id;
    final float width, height;          // plate size in points
    final float focalX, focalY;         // normalized, y down
    final Plate background, plinth, lighting;
    final BlendMode lightingBlend;
    final List<Plate> foregrounds = new ArrayList<>();
    final Quad sleeve;
    final List<Quad> stack = new ArrayList<>();
    final PointF recordCenter;
    final float recordR, squash, tiltDeg, labelR;
    /** Multiply color for album art (mix of white and the scene light), or 0 for none. */
    final int tint;
    final float vignette, grain;
    /** Room scenes on the TV: the tonearm, drawn live in 3D. `armGround` is the deck point under the
     *  pivot (plate points); heights are straight up on screen; angles are in the deck's plane, whose
     *  depth the view squashes by `armSquash`. Null `armGround` = no animated arm. */
    final PointF armGround;
    final float armPivotHeight, armRecordHeight, armSquash, armLength, armAngle0, armRest;
    /** Volume fader track (plate points), or null. */
    final PointF volumeFrom, volumeTo;
    /** Box on the wall where the painting hangs (plate points), or null. */
    final RectF wallArt;
    /** The scene's original wall picture, shown when there's no painting (or null). */
    final Plate wallFallback;

    /** Center of the sleeve + turntable (normalized), and how far the camera can zoom on them. */
    final float contentX, contentY, maxZoom;

    final Bitmap recordTexture, placeholderLabel, placeholderSleeve;
    final Bitmap[] stackPlaceholders = new Bitmap[4];

    static int indexOf(String id) {
        for (int i = 0; i < IDS.length; i++) if (IDS[i].equals(id)) return i;
        return 0;
    }

    /** `root`: "scenes" (warm) or "scenes-green". */
    Scene(AssetManager assets, String root, String id) throws IOException {
        this.id = id;
        try {
            String dir = root + "/" + id + "/";
            JSONObject cfg = new JSONObject(readText(assets, dir + "scene.json"));
            JSONObject plates = new JSONObject(readText(assets, dir + "plates.json"));

            double aspect = cfg.optDouble("aspect", 16.0 / 9.0);
            width = 1920;
            height = Math.round(1920 / aspect);
            JSONArray fp = cfg.optJSONArray("focalPoint");
            focalX = fp != null ? (float) fp.getDouble(0) : 0.5f;
            focalY = fp != null ? (float) fp.getDouble(1) : 0.5f;

            background = plate(assets, dir, plates.optJSONObject("background"));
            plinth = plate(assets, dir, plates.optJSONObject("plinth"));
            JSONArray fg = plates.optJSONArray("foregrounds");
            if (fg != null) for (int i = 0; i < fg.length(); i++) foregrounds.add(plate(assets, dir, fg.getJSONObject(i)));
            JSONObject light = plates.optJSONObject("lighting");
            lighting = plate(assets, dir, light);
            lightingBlend = blend(light != null ? light.optString("blend", "normal") : "normal");

            JSONObject a = plates.optJSONObject("arm");
            if (a != null && a.has("ground")) {
                armGround = point(a.getJSONArray("ground"));
                armPivotHeight = (float) a.getDouble("pivotHeight");
                armRecordHeight = (float) a.getDouble("recordHeight");
                armSquash = (float) a.getDouble("squash");
                armLength = (float) a.getDouble("length");
                armAngle0 = (float) a.getDouble("angle0");
                armRest = (float) a.getDouble("rest");
            } else {
                armGround = null;
                armPivotHeight = armRecordHeight = armLength = armAngle0 = armRest = 0;
                armSquash = 1;
            }
            JSONObject v = plates.optJSONObject("volume");
            volumeFrom = v != null ? point(v.getJSONArray("from")) : null;
            volumeTo = v != null ? point(v.getJSONArray("to")) : null;
            wallFallback = plate(assets, dir, plates.optJSONObject("wallFallback"));
            JSONObject w = plates.optJSONObject("wallArt");
            if (w != null) {
                JSONArray b = w.getJSONArray("box");
                wallArt = new RectF((float) b.getDouble(0) * width, (float) b.getDouble(1) * height,
                        (float) (b.getDouble(0) + b.getDouble(2)) * width, (float) (b.getDouble(1) + b.getDouble(3)) * height);
            } else {
                wallArt = null;
            }

            sleeve = quad(cfg.optJSONObject("sleeve"));
            JSONArray st = cfg.optJSONArray("stack");
            if (st != null) for (int i = 0; i < st.length(); i++) stack.add(quad(st.getJSONObject(i)));

            JSONObject rec = cfg.getJSONObject("record");
            JSONArray c = rec.getJSONArray("center");
            recordCenter = new PointF((float) c.getDouble(0) * width, (float) c.getDouble(1) * height);
            recordR = (float) rec.getDouble("radiusX") * width;
            float ry = (float) rec.getDouble("radiusY") * height;
            squash = Math.min(1f, ry / recordR);
            tiltDeg = (float) rec.optDouble("tiltDeg", 0);
            labelR = recordR * (float) rec.optDouble("labelRatio", 0.33);

            JSONObject t = cfg.optJSONObject("tint");
            tint = t != null ? mixTint(t.getString("color"), (float) t.getDouble("amount")) : 0;
            vignette = (float) cfg.optDouble("vignette", 0.2);
            grain = (float) cfg.optDouble("grain", 0.5);

            // The interesting part: the sleeve plus the deck around the record (plinth, tonearm).
            float cx = recordCenter.x, cy = recordCenter.y, r = recordR;
            float left = cx - r * 1.1f, top = cy - r * 0.9f, right = cx + r * 2f, bottom = cy + r * 1.05f;
            if (sleeve != null) for (PointF p : sleeve.corners) {
                left = Math.min(left, p.x); top = Math.min(top, p.y); right = Math.max(right, p.x); bottom = Math.max(bottom, p.y);
            }
            // Keep most of the painting in view too (its lower 80%: the top may crop a little).
            if (wallArt != null) top = Math.min(top, wallArt.top + wallArt.height() * 0.2f);
            float cw = (right - left) * 1.06f, ch = (bottom - top) * 1.06f;
            contentX = (left + right) / 2 / width;
            contentY = (top + bottom) / 2 / height;
            maxZoom = Math.max(1, Math.min(width / cw, height / ch));
        } catch (org.json.JSONException e) {
            throw new IOException("bad scene " + id, e);
        }
        // Shared by every theme (only one copy is packaged).
        recordTexture = bitmap(assets, "scenes/record.png");
        placeholderLabel = bitmap(assets, "scenes/label.png");
        placeholderSleeve = bitmap(assets, "scenes/sleeve.png");
        for (int i = 0; i < 4; i++) stackPlaceholders[i] = bitmap(assets, root + "/stack" + i + ".png");
    }

    boolean isPerspective() { return squash < 0.995f; }

    private Plate plate(AssetManager assets, String dir, JSONObject o) throws IOException, org.json.JSONException {
        if (o == null) return null;
        JSONArray f = o.getJSONArray("frame");
        RectF r = new RectF((float) f.getDouble(0) * width, (float) f.getDouble(1) * height,
                (float) (f.getDouble(0) + f.getDouble(2)) * width, (float) (f.getDouble(1) + f.getDouble(3)) * height);
        return new Plate(bitmap(assets, dir + o.getString("file")), r);
    }

    private PointF point(JSONArray p) throws org.json.JSONException {
        return new PointF((float) p.getDouble(0) * width, (float) p.getDouble(1) * height);
    }

    /**
     * Deck-plane angle that puts the stylus `d` (plate points, along the record's x radius) from
     * the record's center: the arm swings on a circle around the pivot, so solve the triangle.
     */
    float armAngleAt(float d) {
        // Both in the deck's plane: the record's center sits `armRecordHeight` above the deck.
        double cx = recordCenter.x - armGround.x, cy = (recordCenter.y + armRecordHeight - armGround.y) / armSquash;
        double c = Math.hypot(cx, cy), phi = Math.atan2(cy, cx);
        double k = (armLength * armLength + c * c - d * d) / (2 * armLength * c);
        double off = Math.acos(Math.max(-1, Math.min(1, k)));
        double a1 = phi + off, a2 = phi - off;
        // The arm comes in from the right: take the solution nearer the drawn (playing) pose.
        return (float) (Math.abs(a1 - armAngle0) < Math.abs(a2 - armAngle0) ? a1 : a2);
    }

    private Quad quad(JSONObject o) throws org.json.JSONException {
        if (o == null) return null;
        JSONArray cs = o.getJSONArray("corners");
        PointF[] p = new PointF[4];
        for (int i = 0; i < 4; i++) {
            JSONArray xy = cs.getJSONArray(i);
            p[i] = new PointF((float) xy.getDouble(0) * width, (float) xy.getDouble(1) * height);
        }
        return new Quad(p, o.optBoolean("shadow", true), (float) o.optDouble("gloss", 0), (float) o.optDouble("falloff", 0));
    }

    private static BlendMode blend(String s) {
        switch (s) {
            case "multiply": return BlendMode.MULTIPLY;
            case "softLight": return BlendMode.SOFT_LIGHT;
            case "screen": return BlendMode.SCREEN;
            default: return BlendMode.SRC_OVER;
        }
    }

    /** mix(white, color, amount), as the Mac's TintLayer. */
    private static int mixTint(String hex, float amount) {
        if (amount <= 0) return 0;
        int c = Color.parseColor(hex.startsWith("#") ? hex : "#" + hex);
        float a = Math.min(1f, amount);
        return Color.rgb(Math.round(255 * (1 - a) + a * Color.red(c)),
                Math.round(255 * (1 - a) + a * Color.green(c)),
                Math.round(255 * (1 - a) + a * Color.blue(c)));
    }

    static Bitmap bitmap(AssetManager assets, String path) throws IOException {
        try (InputStream in = assets.open(path)) {
            BitmapFactory.Options o = new BitmapFactory.Options();
            o.inPreferredConfig = Bitmap.Config.ARGB_8888;
            Bitmap b = BitmapFactory.decodeStream(in, null, o);
            if (b == null) throw new IOException("couldn't decode " + path);
            return b;
        }
    }

    static String readText(AssetManager assets, String path) throws IOException {
        try (InputStream in = assets.open(path)) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buf = new byte[8192];
            int n;
            while ((n = in.read(buf)) > 0) out.write(buf, 0, n);
            return new String(out.toByteArray(), StandardCharsets.UTF_8);
        }
    }
}
