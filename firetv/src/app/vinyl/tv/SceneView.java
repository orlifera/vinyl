package app.vinyl.tv;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.BlurMaskFilter;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffColorFilter;
import android.graphics.RadialGradient;
import android.graphics.RectF;
import android.graphics.Shader;
import android.graphics.SweepGradient;
import android.os.SystemClock;
import android.view.View;

import java.util.ArrayList;
import java.util.List;
import java.util.Random;

/**
 * Draws a scene in the Mac app's layer order:
 *   background, sleeve, plinth | record (spins) | stack, foregrounds | lighting (blend) | vignette, grain.
 * Everything except the record and the lighting blend is baked into bitmaps whenever the
 * album or scene changes, so a frame is a handful of bitmap draws.
 */
final class SceneView extends View {
    private static final double OMEGA = 2 * Math.PI * (100.0 / 3.0) / 60;   // 33⅓ rpm, rad/s
    private static final double SPIN_UP = 0.8, SPIN_DOWN = 1.2;              // seconds
    private static final long FADE_MS = 400;
    /** Burn-in care: the picture drifts this many points around, very slowly. */
    private static final float DRIFT = 8;

    private Scene scene;
    private Bitmap artwork;                       // current cover, or null for the placeholder
    private final List<Bitmap> history = new ArrayList<>();

    // Baked layers (plate resolution) and screen overlay (view resolution).
    private Bitmap under, mid, label, sheen, overlay;
    private RectF midRect = new RectF();          // where `mid` sits on the plate
    /** Camera zoom toward the turntable (1 = whole room), and the resolution layers are baked at. */
    private float zoom = 1, bakeScale = 1;
    private RectF prevMidRect;
    private Bitmap prevUnder, prevMid, prevLabel;  // crossfade from
    private long fadeStart = -1;

    private final Paint bitmapPaint = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
    private final Paint lightPaint = new Paint(Paint.FILTER_BITMAP_FLAG);
    private final Paint fadePaint = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
    private final Paint spindlePaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF tmp = new RectF();

    // Spin state, angle in radians, clockwise on screen.
    private boolean spinning;
    private double angle, velocity, rampFrom, rampTo;
    private long rampStart = -1, lastFrame = -1;

    SceneView(Context c) {
        super(c);
        setBackgroundColor(Color.BLACK);
    }

    // MARK: - Inputs

    void setScene(Scene s) {
        scene = s;
        overlay = null;
        prevUnder = prevMid = prevLabel = null;
        fadeStart = -1;
        rebake(false);
    }

    /** New cover (or null for the placeholder). The cover it replaces goes on top of the stack. */
    void setArtwork(Bitmap art, boolean pushHistory) {
        if (art == artwork) return;
        if (pushHistory && artwork != null) {
            history.remove(artwork);
            history.add(0, artwork);
            while (history.size() > 4) history.remove(history.size() - 1);
        }
        if (art != null) history.remove(art);
        artwork = art;
        rebake(true);
    }

    /** 1 = the whole room; larger moves the camera in on the turntable. */
    void setZoom(float z) {
        zoom = z;
        float bs = Math.max(1, Math.min(1.6f, z));
        if (bs != bakeScale) {
            bakeScale = bs;
            prevUnder = prevMid = prevLabel = null;
            fadeStart = -1;
            rebake(false);
        } else {
            invalidate();
        }
    }

    void setSpinning(boolean on) {
        if (on == spinning) return;
        spinning = on;
        rampFrom = velocity;
        rampTo = on ? OMEGA : 0;
        rampStart = SystemClock.uptimeMillis();
        lastFrame = rampStart;
        postInvalidateOnAnimation();
    }

    // MARK: - Baking

    private void rebake(boolean animated) {
        if (scene == null) return;
        if (animated && under != null) {
            prevUnder = under; prevMid = mid; prevLabel = label; prevMidRect = midRect;
            fadeStart = SystemClock.uptimeMillis();
        }
        Scene s = scene;
        int w = Math.round(s.width), h = Math.round(s.height);
        Bitmap art = artwork != null ? artwork : s.placeholderSleeve;

        float bs = bakeScale;
        under = Bitmap.createBitmap(Math.round(w * bs), Math.round(h * bs), Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(under);
        c.scale(bs, bs);
        drawPlate(c, s.background);
        if (s.sleeve != null) drawSleeve(c, s.sleeve, art, s.tint);
        drawPlate(c, s.plinth);

        // Stack + foregrounds, cropped to what they cover (most of the plate is empty).
        // (RectF.union treats an empty rect as containing the origin, so grow by hand.)
        RectF box = new RectF(Float.MAX_VALUE, Float.MAX_VALUE, -Float.MAX_VALUE, -Float.MAX_VALUE);
        for (Scene.Quad q : s.stack) for (android.graphics.PointF p : q.corners) grow(box, p.x, p.y);
        for (Scene.Plate f : s.foregrounds) { grow(box, f.rect.left, f.rect.top); grow(box, f.rect.right, f.rect.bottom); }
        if (box.left > box.right) box.set(0, 0, 1, 1);
        box.inset(-60, -60);   // sleeve shadows
        if (!box.intersect(0, 0, w, h)) box.set(0, 0, 1, 1);
        box.set((float) Math.floor(box.left), (float) Math.floor(box.top), (float) Math.ceil(box.right), (float) Math.ceil(box.bottom));
        midRect = new RectF(box);
        mid = Bitmap.createBitmap(Math.max(1, Math.round(box.width() * bs)), Math.max(1, Math.round(box.height() * bs)),
                Bitmap.Config.ARGB_8888);
        c = new Canvas(mid);
        c.scale(bs, bs);
        c.translate(-box.left, -box.top);
        for (int i = s.stack.size() - 1; i >= 0; i--) {
            Bitmap img = i < history.size() ? history.get(i) : s.stackPlaceholders[i % 4];
            drawSleeve(c, s.stack.get(i), img, s.tint);
        }
        for (Scene.Plate f : s.foregrounds) drawPlate(c, f);

        label = makeLabel(artwork != null ? artwork : s.placeholderLabel, s);
        if (!animated || sheen == null) sheen = makeSheen(s, bs);
        invalidate();
    }

    private static void grow(RectF r, float x, float y) {
        r.left = Math.min(r.left, x); r.top = Math.min(r.top, y);
        r.right = Math.max(r.right, x); r.bottom = Math.max(r.bottom, y);
    }

    private void drawPlate(Canvas c, Scene.Plate p) {
        if (p != null) c.drawBitmap(p.image, null, p.rect, bitmapPaint);
    }

    /** Album art warped onto the quad (homography), with tint, light falloff, gloss and shadow. */
    private static void drawSleeve(Canvas c, Scene.Quad q, Bitmap art, int tint) {
        final int S = 800;
        Bitmap local = Bitmap.createBitmap(S, S, Bitmap.Config.ARGB_8888);
        Canvas lc = new Canvas(local);
        Paint p = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
        if (tint != 0) p.setColorFilter(new PorterDuffColorFilter(tint, PorterDuff.Mode.MULTIPLY));
        lc.drawBitmap(art, aspectFill(art.getWidth(), art.getHeight()), new RectF(0, 0, S, S), p);
        if (q.falloff > 0) {
            // Soft left-to-right light falloff (matte finish). Mac: from (0, 0.7) to (1, 0.3), y up.
            Paint g = new Paint();
            g.setShader(new LinearGradient(0, 0.3f * S, S, 0.7f * S,
                    new int[]{Color.argb(Math.round(255 * q.falloff * 0.25f), 255, 255, 255), 0,
                            Color.argb(Math.round(255 * q.falloff), 0, 0, 0)},
                    new float[]{0, 0.4f, 1}, Shader.TileMode.CLAMP));
            lc.drawRect(0, 0, S, S, g);
        }
        if (q.gloss > 0) {
            // Diagonal glossy glint, bottom-left to top-right.
            float[] a = {0, 0, 0.22f, 0.05f, 0, 0.12f, 0};
            int[] cols = new int[a.length];
            for (int i = 0; i < a.length; i++) cols[i] = Color.argb(Math.round(255 * a[i] * q.gloss), 255, 255, 255);
            Paint g = new Paint();
            g.setShader(new LinearGradient(0, S, S, 0, cols, new float[]{0, 0.22f, 0.30f, 0.36f, 0.55f, 0.62f, 0.75f},
                    Shader.TileMode.CLAMP));
            lc.drawRect(0, 0, S, S, g);
        }

        Matrix m = new Matrix();
        float[] src = {0, 0, S, 0, S, S, 0, S};
        float[] dst = new float[8];
        for (int i = 0; i < 4; i++) { dst[2 * i] = q.corners[i].x; dst[2 * i + 1] = q.corners[i].y; }
        m.setPolyToPoly(src, 0, dst, 0, 4);

        if (q.shadow) {
            // Mac: shadow offset (10, -16) and radius 22 in a 1000-point local space, 50% black.
            float k = S / 1000f;
            Path shadow = new Path();
            shadow.addRect(10 * k, 16 * k, S + 10 * k, S + 16 * k, Path.Direction.CW);
            shadow.transform(m);
            float scale = (float) Math.hypot(dst[2] - dst[0], dst[3] - dst[1]) / S;
            Paint sp = new Paint(Paint.ANTI_ALIAS_FLAG);
            sp.setColor(Color.argb(128, 0, 0, 0));
            sp.setMaskFilter(new BlurMaskFilter(Math.max(1f, 22 * k * scale), BlurMaskFilter.Blur.NORMAL));
            c.drawPath(shadow, sp);
        }
        c.save();
        c.concat(m);
        c.drawBitmap(local, 0, 0, new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG));
        c.restore();
        local.recycle();
    }

    /** Source rect that center-crops an image to a square. */
    private static android.graphics.Rect aspectFill(int w, int h) {
        int side = Math.min(w, h);
        int x = (w - side) / 2, y = (h - side) / 2;
        return new android.graphics.Rect(x, y, x + side, y + side);
    }

    /** Circular label: center-cropped art, tinted. */
    private static Bitmap makeLabel(Bitmap art, Scene s) {
        int size = Math.max(64, Math.min(800, Math.round(5 * s.labelR)));
        Bitmap b = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(b);
        Path circle = new Path();
        circle.addCircle(size / 2f, size / 2f, size / 2f, Path.Direction.CW);
        c.clipPath(circle);
        Paint p = new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG);
        if (s.tint != 0) p.setColorFilter(new PorterDuffColorFilter(s.tint, PorterDuff.Mode.MULTIPLY));
        c.drawBitmap(art, aspectFill(art.getWidth(), art.getHeight()), new RectF(0, 0, size, size), p);
        return b;
    }

    /** Two opposing soft highlights on the grooves; light from the top left. Doesn't rotate. */
    private static Bitmap makeSheen(Scene s, float bs) {
        int size = Math.max(16, Math.round(2 * s.recordR * bs));
        float r = size / 2f, labelR = s.labelR * size / (2 * s.recordR);
        Bitmap b = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(b);
        Path ring = new Path();
        ring.setFillType(Path.FillType.EVEN_ODD);
        ring.addCircle(r, r, r * 0.985f, Path.Direction.CW);
        ring.addCircle(r, r, labelR + r * 0.02f, Path.Direction.CW);
        float[] a = {0, 0, 0.13f, 0.02f, 0, 0, 0, 0.09f, 0.015f, 0, 0};
        float[] pos = {0, 0.03f, 0.10f, 0.16f, 0.22f, 0.5f, 0.53f, 0.60f, 0.66f, 0.72f, 1};
        int[] cols = new int[a.length];
        for (int i = 0; i < a.length; i++) cols[i] = Color.argb(Math.round(255 * a[i]), 255, 255, 255);
        SweepGradient g = new SweepGradient(r, r, cols, pos);
        Matrix rot = new Matrix();
        rot.setRotate(189, r, r);      // first highlight (at 0.10) lands at the upper left
        g.setLocalMatrix(rot);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setShader(g);
        c.drawPath(ring, p);
        return b;
    }

    /** Vignette and film grain, in screen space. */
    private Bitmap makeOverlay(int w, int h) {
        Bitmap b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(b);
        float v = scene.vignette;
        if (v > 0) {
            RadialGradient g = new RadialGradient(w / 2f, h / 2f, 0.7f * w,
                    new int[]{0, 0, Color.argb(Math.round(255 * v * 0.6f), 0, 0, 0), Color.argb(Math.round(255 * v), 0, 0, 0)},
                    new float[]{0, 0.45f, 0.75f, 1}, Shader.TileMode.CLAMP);
            Matrix m = new Matrix();
            m.setScale(1, h / (float) w, w / 2f, h / 2f);
            g.setLocalMatrix(m);
            Paint p = new Paint();
            p.setShader(g);
            c.drawRect(0, 0, w, h, p);
        }
        if (scene.grain > 0) {
            Paint p = new Paint();
            p.setShader(new BitmapShader(grainTile(), Shader.TileMode.REPEAT, Shader.TileMode.REPEAT));
            p.setAlpha(Math.round(255 * scene.grain));
            c.drawRect(0, 0, w, h, p);
        }
        return b;
    }

    /** Balanced light/dark specks at low alpha (the Mac's Grain.tile). */
    private static Bitmap grainTile() {
        int n = 256;
        int[] px = new int[n * n];
        Random rng = new Random(0x5eed);
        for (int i = 0; i < px.length; i++) {
            double u = (rng.nextInt(1000) + rng.nextInt(1000) + rng.nextInt(1000)) / 3000.0 - 0.5;
            double a = Math.min(1, Math.abs(u) * 2) * 0.09;
            int alpha = (int) Math.round(a * 255);
            px[i] = u > 0 ? Color.argb(alpha, 255, 255, 255) : Color.argb(alpha, 0, 0, 0);
        }
        return Bitmap.createBitmap(px, n, n, Bitmap.Config.ARGB_8888);
    }

    // MARK: - Drawing

    @Override
    protected void onSizeChanged(int w, int h, int ow, int oh) {
        overlay = null;
    }

    @Override
    protected void onDraw(Canvas canvas) {
        Scene s = scene;
        if (s == null || under == null) return;
        long now = SystemClock.uptimeMillis();
        boolean animating = step(now);

        int W = getWidth(), H = getHeight();
        // Aspect-fill (slightly overscanned so the drift never shows an edge), focal point kept centered.
        // Zooming in centers on the sleeve and turntable (never further than they fit).
        float z = Math.max(1, Math.min(zoom, s.maxZoom));
        float sc = Math.max(W / s.width, H / s.height) * z * (1 + 2 * DRIFT / Math.min(s.width, s.height));
        float sw = s.width * sc, sh = s.height * sc;
        float k = Math.min(1, (z - 1) / 0.3f);
        // Aim a little below the content so it sits high, leaving the desk for subtitle and lyrics.
        float fx = s.focalX + (s.contentX - s.focalX) * k, fy = s.focalY + (s.contentY + 0.06f - s.focalY) * k;
        float ox = clamp(W / 2f - fx * sw, W - sw, 0);
        float oy = clamp(H / 2f - fy * sh, H - sh, 0);
        double t = System.currentTimeMillis() / 1000.0;
        float dx = (float) (DRIFT * Math.sin(2 * Math.PI * t / 613)), dy = (float) (DRIFT * Math.sin(2 * Math.PI * t / 887));
        ox = clamp(ox + dx * sc, W - sw, 0);
        oy = clamp(oy + dy * sc, H - sh, 0);

        float fade = 1;
        if (fadeStart >= 0) {
            fade = Math.min(1, (now - fadeStart) / (float) FADE_MS);
            if (fade >= 1) { fadeStart = -1; prevUnder = prevMid = prevLabel = null; }
            else animating = true;
        }

        canvas.save();
        canvas.translate(ox, oy);
        canvas.scale(sc, sc);
        tmp.set(0, 0, s.width, s.height);
        drawFaded(canvas, prevUnder, tmp, under, tmp, fade);
        drawRecord(canvas, s, fade);
        drawFaded(canvas, prevMid, prevMidRect, mid, midRect, fade);
        if (s.lighting != null) {
            lightPaint.setBlendMode(s.lightingBlend);
            canvas.drawBitmap(s.lighting.image, null, s.lighting.rect, lightPaint);
        }
        canvas.restore();

        if (overlay == null || overlay.getWidth() != W || overlay.getHeight() != H) overlay = makeOverlay(W, H);
        canvas.drawBitmap(overlay, 0, 0, null);

        if (animating) postInvalidateOnAnimation();
        else postInvalidateDelayed(20_000);   // keep the slow drift moving
    }

    private void drawFaded(Canvas c, Bitmap from, RectF fromRect, Bitmap to, RectF toRect, float fade) {
        if (from != null && fade < 1) {
            c.drawBitmap(from, null, fromRect, bitmapPaint);
            fadePaint.setAlpha(Math.round(255 * fade));
            c.drawBitmap(to, null, toRect, fadePaint);
        } else {
            c.drawBitmap(to, null, toRect, bitmapPaint);
        }
    }

    private void drawRecord(Canvas c, Scene s, float fade) {
        float r = s.recordR, lr = s.labelR;
        c.save();
        c.translate(s.recordCenter.x, s.recordCenter.y);
        c.rotate(s.tiltDeg);
        c.scale(1, s.squash);
        c.save();
        c.rotate((float) Math.toDegrees(angle));
        c.drawBitmap(s.recordTexture, null, new RectF(-r, -r, r, r), bitmapPaint);
        RectF lrect = new RectF(-lr, -lr, lr, lr);
        if (prevLabel != null && fade < 1) {
            c.drawBitmap(prevLabel, null, lrect, bitmapPaint);
            fadePaint.setAlpha(Math.round(255 * fade));
            c.drawBitmap(label, null, lrect, fadePaint);
        } else {
            c.drawBitmap(label, null, lrect, bitmapPaint);
        }
        c.restore();
        c.drawBitmap(sheen, null, new RectF(-r, -r, r, r), bitmapPaint);
        c.restore();
        drawSpindle(c, s);
    }

    /** Upright pin for perspective scenes, a round cap for the overhead one. */
    private void drawSpindle(Canvas c, Scene s) {
        float sp = Math.max(5, s.recordR * 0.022f);
        float cx = s.recordCenter.x, cy = s.recordCenter.y;
        c.save();
        c.rotate(s.tiltDeg, cx, cy);
        spindlePaint.setShadowLayer(2, 1, 2, Color.argb(128, 0, 0, 0));
        if (s.isPerspective()) {
            float pinH = sp * 2.4f;
            RectF rr = new RectF(cx - sp * 0.7f, cy + sp - pinH, cx + sp * 0.7f, cy + sp);
            spindlePaint.setShader(new LinearGradient(rr.left, 0, rr.right, 0,
                    new int[]{gray(0.45f), gray(1f), gray(0.6f), gray(0.3f)}, null, Shader.TileMode.CLAMP));
            c.drawRoundRect(rr, sp * 0.7f, sp * 0.5f, spindlePaint);
        } else {
            spindlePaint.setShader(new RadialGradient(cx - sp * 0.3f, cy - sp * 0.35f, sp * 1.3f,
                    new int[]{gray(1f), gray(0.62f), gray(0.35f)}, null, Shader.TileMode.CLAMP));
            c.drawCircle(cx, cy, sp, spindlePaint);
        }
        c.restore();
    }

    private static int gray(float v) { int g = Math.round(255 * v); return Color.rgb(g, g, g); }

    private static float clamp(float v, float lo, float hi) { return Math.max(lo, Math.min(hi, v)); }

    /** Advances the platter like a real one: eases up to speed, coasts down. Returns true while moving. */
    private boolean step(long now) {
        double dt = lastFrame < 0 ? 0 : Math.min(0.1, (now - lastFrame) / 1000.0);
        lastFrame = now;
        double v = velocity;
        if (rampStart >= 0) {
            double dur = rampTo > rampFrom ? SPIN_UP : SPIN_DOWN;
            double p = Math.min(1, (now - rampStart) / 1000.0 / dur);
            double e = p * p * (3 - 2 * p);
            v = rampFrom + (rampTo - rampFrom) * e;
            if (p >= 1) rampStart = -1;
        }
        angle = (angle + 0.5 * (velocity + v) * dt) % (2 * Math.PI);
        velocity = v;
        return velocity != 0 || rampStart >= 0;
    }
}
