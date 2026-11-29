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
    // Tonearm: current deck-plane angle, and an animated move (lift, swing, set down).
    private float armAngle = Float.NaN, armTarget = Float.NaN, armFrom, lift;
    private long armMoveStart = -1;
    private static final long ARM_MOVE_MS = 1700;
    // Volume fader: shown position eases toward the soundbar's volume (0–1; -1 = unknown).
    private float volumeShown = -1, volumeTarget = -1;
    private final Paint capPaint = new Paint(Paint.ANTI_ALIAS_FLAG);
    // Painting on the wall: its own layer (frame and plaque baked in), crossfaded on change.
    private Bitmap painting, paintLayer, prevPaintLayer;
    private String paintingCaption;
    private final RectF paintRect = new RectF();
    private long paintFadeStart = -1;
    private static final long PAINT_FADE_MS = 1200;
    private static final float PAINT_MARGIN = 40;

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
        armAngle = armTarget = Float.NaN;
        armMoveStart = -1;
        rebakePainting();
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

    /**
     * Where the tonearm should be: on the record (its position following the song's progress,
     * 0–1, or -1 if unknown) while playing, otherwise on its rest. Big moves are animated.
     */
    void setArm(boolean playing, float progress) {
        Scene s = scene;
        if (s == null || s.armGround == null) return;
        float target = playing ? s.armAngleAt(s.recordR * (0.93f - 0.55f * (progress < 0 ? 0.25f : Math.min(1, progress))))
                               : s.armRest;
        if (Float.isNaN(armAngle)) { armAngle = armTarget = target; invalidate(); return; }
        if (Math.abs(target - armTarget) < 0.0005f) return;
        boolean big = Math.abs(target - armAngle) > 0.08f;
        armTarget = target;
        if (big) {
            armFrom = armAngle;
            armMoveStart = SystemClock.uptimeMillis();
        }
        postInvalidateOnAnimation();
    }

    /** Soundbar volume 0–100, or -1 if unknown. */
    void setVolume(int v) {
        float t = v < 0 ? -1 : Math.min(1, v / 100f);
        if (t == volumeTarget) return;
        volumeTarget = t;
        if (volumeShown < 0) volumeShown = t;
        postInvalidateOnAnimation();
    }

    /** The painting on the wall, and its layer from bakePainting() (crossfades in). */
    void setPainting(Bitmap b, String caption, Bitmap layer) {
        painting = b;
        paintingCaption = caption;
        prevPaintLayer = paintLayer;
        paintLayer = layer;
        paintFadeStart = SystemClock.uptimeMillis();
        postInvalidateOnAnimation();
    }

    /** Current scene and bake scale, for baking a painting layer off the main thread. */
    Scene scene() { return scene; }

    float bakeScale() { return bakeScale; }

    /** Frame, painting and plaque for `s`'s wall, as a layer (safe on any thread). Null if no wall. */
    static Bitmap bakePainting(Scene s, Bitmap img, String caption, float bs) {
        if (s == null || s.wallArt == null || img == null) return null;
        RectF r = new RectF(s.wallArt);
        r.inset(-PAINT_MARGIN, -PAINT_MARGIN);
        Bitmap b = Bitmap.createBitmap(Math.round(r.width() * bs), Math.round(r.height() * bs), Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(b);
        c.scale(bs, bs);
        c.translate(-r.left, -r.top);
        drawPainting(c, s.wallArt, img, caption);
        return b;
    }

    /** Re-bakes the painting layer for the current scene/zoom (on scene or zoom changes). */
    private void rebakePainting() {
        prevPaintLayer = null;
        paintFadeStart = -1;
        paintLayer = bakePainting(scene, painting, paintingCaption, bakeScale);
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
            rebakePainting();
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
        if (s.wallFallback != null && paintLayer == null) {
            canvas.drawBitmap(s.wallFallback.image, null, s.wallFallback.rect, bitmapPaint);
        }
        if (s.wallArt != null && (paintLayer != null || prevPaintLayer != null)) {
            paintRect.set(s.wallArt);
            paintRect.inset(-PAINT_MARGIN, -PAINT_MARGIN);
            float pf = 1;
            if (paintFadeStart >= 0) {
                pf = Math.min(1, (now - paintFadeStart) / (float) PAINT_FADE_MS);
                if (pf >= 1) { paintFadeStart = -1; prevPaintLayer = null; } else animating = true;
            }
            if (prevPaintLayer != null && pf < 1) {
                fadePaint.setAlpha(Math.round(255 * (1 - pf)));
                canvas.drawBitmap(prevPaintLayer, null, paintRect, fadePaint);
            }
            if (paintLayer != null) {
                fadePaint.setAlpha(Math.round(255 * pf));
                canvas.drawBitmap(paintLayer, null, paintRect, fadePaint);
            }
        }
        drawRecord(canvas, s, fade);
        if (s.volumeFrom != null) animating |= drawVolumeCap(canvas, s);
        drawFaded(canvas, prevMid, prevMidRect, mid, midRect, fade);
        if (s.armGround != null) animating |= drawArm(canvas, s, now);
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

    // Tonearm paints (reused every frame).
    private final Paint armTube = new Paint(Paint.ANTI_ALIAS_FLAG), armShadow = new Paint(Paint.ANTI_ALIAS_FLAG),
            armPart = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final Path armPath = new Path(), shellPath = new Path();
    private final float[] pt = new float[2], p0 = new float[2], p1 = new float[2], c0 = new float[2], c1 = new float[2];
    private final RectF drum = new RectF(), capRect = new RectF();
    private final BlurMaskFilter armBlur = new BlurMaskFilter(5, BlurMaskFilter.Blur.NORMAL);
    private final LinearGradient drumShade = new LinearGradient(0, -14, 0, 14,
            new int[]{gray(0.98f), gray(0.62f), gray(0.84f), gray(0.30f)}, null, Shader.TileMode.CLAMP);
    private final LinearGradient capShade = new LinearGradient(-6, 0, 6, 0,
            new int[]{gray(0.6f), gray(0.98f), gray(0.75f), gray(0.55f)}, null, Shader.TileMode.CLAMP);
    // Gimbal gradients sit at the (fixed) pivot: made once per scene.
    private LinearGradient gimbalOuter, gimbalInner;
    private Scene gimbalFor;

    /** Screen point for a spot on the arm: `u` along it, `v` sideways (deck plane), `h` up. */
    private void project(Scene s, float angle, float u, float v, float h, float[] out) {
        float ex = (float) Math.cos(angle), ey = (float) Math.sin(angle);
        float x = u * ex - v * ey, y = u * ey + v * ex;
        out[0] = s.armGround.x + x;
        out[1] = s.armGround.y + y * s.armSquash - h;
    }

    /** Arm height `u` along it: from the pivot down to just above the record, plus any lift. */
    private float armHeight(Scene s, float u) {
        float f = Math.max(0, u) / s.armLength;
        return s.armPivotHeight * (1 - f) + (s.armRecordHeight + 3) * f + lift * f;
    }

    /** S-shaped tube: a gentle sideways wave along the arm. */
    private static float armBend(float u, float L) {
        return (float) (0.055 * L * Math.sin(2 * Math.PI * Math.min(1, Math.max(0, u / (L * 0.86f)))));
    }

    /**
     * Tonearm, drawn in 3D at its current angle: shadow, counterweight, S-shaped tube, gimbal and
     * headshell. Moves are animated (lift, swing, set down). Returns true while moving.
     */
    private boolean drawArm(Canvas c, Scene s, long now) {
        if (Float.isNaN(armAngle)) armAngle = armTarget = s.armRest;
        boolean moving = false;
        lift = 0;
        if (armMoveStart >= 0) {
            float t = Math.min(1, (now - armMoveStart) / (float) ARM_MOVE_MS);
            float swing = Math.max(0, Math.min(1, (t - 0.18f) / 0.64f));
            swing = swing * swing * (3 - 2 * swing);
            armAngle = armFrom + (armTarget - armFrom) * swing;
            float up = t < 0.18f ? t / 0.18f : t > 0.82f ? (1 - t) / 0.18f : 1;
            lift = 12 * (up * up * (3 - 2 * up));
            if (t >= 1) { armMoveStart = -1; armAngle = armTarget; lift = 0; } else moving = true;
        } else if (Math.abs(armTarget - armAngle) > 0.0002f) {
            armAngle += (armTarget - armAngle) * 0.08f;   // follow the song's progress, gently
            moving = true;
        }
        float a = armAngle, L = s.armLength;
        int n = 24;

        // Shadow on the deck / record (heights flattened, nudged away from the light).
        armPath.reset();
        for (int i = 0; i <= n; i++) {
            float u = L * i / n;
            project(s, a, u, armBend(u, L), Math.min(armHeight(s, u), s.armRecordHeight) - 0, pt);
            if (i == 0) armPath.moveTo(pt[0] + 6, pt[1] + 8); else armPath.lineTo(pt[0] + 6, pt[1] + 8);
        }
        armShadow.setStyle(Paint.Style.STROKE);
        armShadow.setStrokeCap(Paint.Cap.ROUND);
        armShadow.setStrokeWidth(6);
        armShadow.setColor(Color.argb((int) (70 - lift * 3), 0, 0, 0));
        armShadow.setMaskFilter(armBlur);
        c.drawPath(armPath, armShadow);

        // Counterweight behind the pivot, on a short stub: a ridged drum along the arm's axis.
        project(s, a, 0, 0, s.armPivotHeight, p0);
        project(s, a, -L * 0.16f, 0, s.armPivotHeight + 3, p1);
        armTube.setStyle(Paint.Style.STROKE);
        armTube.setStrokeCap(Paint.Cap.ROUND);
        armTube.setStrokeWidth(4);
        armTube.setShader(null);
        armTube.setColor(Color.rgb(150, 150, 155));
        c.drawLine(p0[0], p0[1], p1[0], p1[1], armTube);
        float axis = (float) Math.toDegrees(Math.atan2(p1[1] - p0[1], p1[0] - p0[0]));
        float along = (float) Math.hypot(p1[0] - p0[0], p1[1] - p0[1]);
        float drumLen = Math.max(14, Math.min(32, 18 + along * 0.25f));
        c.save();
        c.translate(p1[0], p1[1]);
        c.rotate(axis);
        drum.set(-drumLen / 2, -14, drumLen / 2, 14);
        armPart.setShader(drumShade);
        c.drawRoundRect(drum, 4, 4, armPart);
        armPart.setShader(null);
        armPart.setColor(Color.argb(56, 0, 0, 0));
        for (int k = 0; k < 6; k++) {
            float x = drum.left + 3 + k * (drum.width() - 6) / 5;
            c.drawRect(x, drum.top, x + 1.1f, drum.bottom, armPart);
        }
        armPart.setColor(Color.argb(215, 25, 25, 25));
        c.drawRect(drum.right - 5, drum.top, drum.right, drum.bottom, armPart);
        c.restore();

        // Tube: dark edge, body, highlight.
        armPath.reset();
        for (int i = 0; i <= n; i++) {
            float u = L * 0.93f * i / n;
            project(s, a, u, armBend(u, L), armHeight(s, u), pt);
            if (i == 0) armPath.moveTo(pt[0], pt[1]); else armPath.lineTo(pt[0], pt[1]);
        }
        armTube.setStrokeJoin(Paint.Join.ROUND);
        armTube.setStrokeWidth(6.5f); armTube.setColor(Color.rgb(112, 112, 118)); c.drawPath(armPath, armTube);
        armTube.setStrokeWidth(4.5f); armTube.setColor(Color.rgb(200, 200, 205)); c.drawPath(armPath, armTube);
        c.save(); c.translate(0, -1.4f);
        armTube.setStrokeWidth(1.4f); armTube.setColor(Color.argb(240, 255, 255, 255)); c.drawPath(armPath, armTube);
        c.restore();

        // Gimbal: two chrome rings at the pivot.
        if (gimbalFor != s) {
            gimbalFor = s;
            gimbalOuter = new LinearGradient(p0[0] - 15, p0[1] - 14, p0[0] + 15, p0[1] + 14,
                    new int[]{Color.WHITE, gray(0.55f), gray(0.25f)}, null, Shader.TileMode.CLAMP);
            gimbalInner = new LinearGradient(p0[0] - 10, p0[1] - 9, p0[0] + 10, p0[1] + 9,
                    new int[]{gray(0.2f), gray(0.7f), gray(0.95f)}, null, Shader.TileMode.CLAMP);
        }
        armPart.setShader(gimbalOuter);
        c.drawOval(p0[0] - 15, p0[1] - 13.5f, p0[0] + 15, p0[1] + 13.5f, armPart);
        armPart.setShader(gimbalInner);
        c.drawOval(p0[0] - 10, p0[1] - 9, p0[0] + 10, p0[1] + 9, armPart);
        armPart.setShader(null);
        armPart.setColor(Color.rgb(20, 20, 22));
        c.drawCircle(p0[0], p0[1], 3, armPart);

        // Headshell (a plate, angled a little off the arm), cartridge, stylus guard, finger lift.
        float hs = L * 0.93f, he = L + 6, w = 8, off = 0.38f;   // headshell offset angle (rad)
        float ha = a + off * 0;   // the plate follows the arm; its offset shows as the sideways step
        Path shell = shellPath;
        shell.reset();
        float bend = armBend(hs, L);
        for (int i = 0; i < 4; i++) {
            float qu = i == 0 || i == 3 ? hs : he;
            float qv = i == 0 ? bend - w : i == 1 ? bend - w + 3 : i == 2 ? bend + w - 1 : bend + w;
            project(s, ha, qu, qv, armHeight(s, qu) + 1, pt);
            if (i == 0) shell.moveTo(pt[0], pt[1]); else shell.lineTo(pt[0], pt[1]);
        }
        shell.close();
        armPart.setColor(Color.rgb(48, 48, 52));
        armPart.setShadowLayer(4, 2, 4, Color.argb(120, 0, 0, 0));
        c.drawPath(shell, armPart);
        armPart.clearShadowLayer();
        // Cartridge body under the front of the headshell.
        project(s, ha, he - 16, armBend(hs, L), armHeight(s, he) - 2, c0);
        project(s, ha, he - 2, armBend(hs, L), armHeight(s, he) - 2, c1);
        armPart.setStyle(Paint.Style.STROKE);
        armPart.setStrokeCap(Paint.Cap.BUTT);
        armPart.setStrokeWidth(9);
        armPart.setColor(Color.rgb(16, 16, 18));
        c.drawLine(c0[0], c0[1], c1[0], c1[1], armPart);
        armPart.setStrokeWidth(3);
        armPart.setColor(Color.rgb(200, 52, 40));
        c.drawLine(c0[0], c0[1] + 4.5f, c1[0], c1[1] + 4.5f, armPart);
        // Finger lift: a thin wire curving up from the headshell's side.
        project(s, ha, he - 6, armBend(hs, L) - w - 2, armHeight(s, he) + 2, c0);
        project(s, ha, he + 4, armBend(hs, L) - w - 12, armHeight(s, he) + 9, c1);
        armPart.setStrokeWidth(1.6f);
        armPart.setStrokeCap(Paint.Cap.ROUND);
        armPart.setColor(Color.rgb(190, 190, 196));
        c.drawLine(c0[0], c0[1], c1[0], c1[1], armPart);
        armPart.setStyle(Paint.Style.FILL);
        return moving;
    }

    /** Silver fader cap at the soundbar's volume. Returns true while easing. */
    private boolean drawVolumeCap(Canvas c, Scene s) {
        float v = volumeShown < 0 ? 0.5f : volumeShown;
        boolean moving = false;
        if (volumeTarget >= 0 && Math.abs(volumeTarget - volumeShown) > 0.002f) {
            volumeShown += (volumeTarget - volumeShown) * 0.15f;
            moving = true;
        }
        float x = s.volumeFrom.x + (s.volumeTo.x - s.volumeFrom.x) * v;
        float y = s.volumeFrom.y + (s.volumeTo.y - s.volumeFrom.y) * v;
        c.save();
        c.translate(x, y);
        capPaint.setShader(null);
        capPaint.setColor(Color.rgb(80, 80, 84));
        capPaint.setShadowLayer(3, 2, 3, Color.argb(120, 0, 0, 0));
        capRect.set(-6, -2, 6, 4);
        c.drawRoundRect(capRect, 2, 2, capPaint);
        capPaint.clearShadowLayer();
        capPaint.setShader(capShade);
        capRect.set(-6, -5, 6, 1);
        c.drawRoundRect(capRect, 2, 2, capPaint);
        capPaint.setShader(null);
        capPaint.setColor(Color.argb(200, 30, 30, 30));
        c.drawRect(-0.5f, -4, 0.5f, 0, capPaint);
        c.restore();
        return moving;
    }

    /** Framed painting, sized to its own shape inside `box`, with a small brass plaque under it. */
    private static void drawPainting(Canvas c, RectF box, Bitmap img, String caption) {
        float plaqueH = caption != null ? 22 : 0;
        float t = Math.min(box.width(), box.height()) * 0.045f;        // frame width
        float maxW = box.width() - 2 * t, maxH = box.height() - 2 * t - plaqueH - 10;
        float a = img.getWidth() / (float) img.getHeight();
        float w = Math.min(maxW, maxH * a), h = w / a;
        float cx = box.centerX(), top = box.top + (box.height() - plaqueH - 10 - (h + 2 * t)) / 2;
        RectF inner = new RectF(cx - w / 2, top + t, cx + w / 2, top + t + h);
        RectF outer = new RectF(inner.left - t, inner.top - t, inner.right + t, inner.bottom + t);

        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        p.setColor(Color.argb(140, 0, 0, 0));
        p.setMaskFilter(new BlurMaskFilter(t * 0.9f, BlurMaskFilter.Blur.NORMAL));
        c.drawRect(outer.left + t * 0.3f, outer.top + t * 0.6f, outer.right + t * 0.5f, outer.bottom + t * 0.9f, p);
        p.setMaskFilter(null);
        // Dark wood frame with a lighter top-left bevel.
        p.setShader(new LinearGradient(outer.left, outer.top, outer.right, outer.bottom,
                new int[]{Color.rgb(58, 44, 34), Color.rgb(30, 22, 17), Color.rgb(44, 33, 25)}, null, Shader.TileMode.CLAMP));
        c.drawRect(outer, p);
        p.setShader(null);
        // Gold lip.
        p.setStyle(Paint.Style.STROKE);
        p.setStrokeWidth(Math.max(1.5f, t * 0.16f));
        p.setShader(new LinearGradient(inner.left, inner.top, inner.right, inner.bottom,
                new int[]{Color.rgb(236, 206, 140), Color.rgb(150, 112, 50), Color.rgb(220, 186, 118)}, null, Shader.TileMode.CLAMP));
        c.drawRect(inner.left - p.getStrokeWidth() / 2, inner.top - p.getStrokeWidth() / 2,
                inner.right + p.getStrokeWidth() / 2, inner.bottom + p.getStrokeWidth() / 2, p);
        p.setShader(null);
        p.setStyle(Paint.Style.FILL);
        c.drawBitmap(img, null, inner, new Paint(Paint.FILTER_BITMAP_FLAG | Paint.ANTI_ALIAS_FLAG));
        // Faint glass sheen.
        p.setShader(new LinearGradient(inner.left, inner.top, inner.right, inner.bottom,
                new int[]{Color.argb(26, 255, 255, 255), 0, Color.argb(10, 255, 255, 255)}, new float[]{0, 0.45f, 1}, Shader.TileMode.CLAMP));
        c.drawRect(inner, p);
        p.setShader(null);

        if (caption != null) {
            Paint tp = new Paint(Paint.ANTI_ALIAS_FLAG);
            tp.setTypeface(android.graphics.Typeface.create(android.graphics.Typeface.SERIF, android.graphics.Typeface.BOLD));
            tp.setTextSize(9);
            tp.setColor(Color.rgb(48, 36, 18));
            String text = caption;
            float maxText = Math.min(outer.width() * 0.8f, 300);
            while (tp.measureText(text) > maxText && text.length() > 4) text = text.substring(0, text.length() - 2);
            if (!text.equals(caption)) text = text.trim() + "…";
            float pw = tp.measureText(text) + 16;
            RectF plaque = new RectF(cx - pw / 2, outer.bottom + 8, cx + pw / 2, outer.bottom + 8 + 15);
            p.setColor(Color.argb(90, 0, 0, 0));
            c.drawRect(plaque.left + 1, plaque.top + 2, plaque.right + 1, plaque.bottom + 2, p);
            p.setShader(new LinearGradient(plaque.left, plaque.top, plaque.right, plaque.bottom,
                    new int[]{Color.rgb(226, 194, 120), Color.rgb(176, 138, 66), Color.rgb(214, 180, 108)}, null, Shader.TileMode.CLAMP));
            c.drawRect(plaque, p);
            p.setShader(null);
            c.drawText(text, plaque.left + 8, plaque.bottom - 4, tp);
        }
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
