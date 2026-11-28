package app.vinyl.tv;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapShader;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.LinearGradient;
import android.graphics.Matrix;
import android.graphics.Paint;
import android.graphics.RectF;
import android.graphics.Shader;
import android.os.SystemClock;
import android.view.View;

import java.util.ArrayList;
import java.util.List;

/**
 * "Recently played": an endless wall of album covers, tilted a little and drifting slowly
 * (so nothing sits still on the screen). Every few seconds one cover turns over to another.
 */
final class WallView extends View {
    private static final float SPEED = 14;          // px per second, along the drift
    private static final long FLIP_EVERY_MS = 6000, FLIP_MS = 900;

    private final List<Bitmap> covers = new ArrayList<>();
    private final List<Paint> paints = new ArrayList<>();
    private final Paint shade = new Paint(), edge = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final RectF r = new RectF();
    private final Matrix m = new Matrix();
    private long start = SystemClock.uptimeMillis();
    // The cell that's flipping, and what it shows before/after.
    private long flipStart = -1;
    private int flipCol, flipRow, flipTo;
    private final java.util.Map<Long, Integer> overrides = new java.util.HashMap<>();
    private final java.util.Random rng = new java.util.Random();
    private int background = Color.rgb(10, 17, 13);

    void setBackgroundTone(int c) { background = c; invalidate(); }

    WallView(Context c) {
        super(c);
        edge.setStyle(Paint.Style.STROKE);
        edge.setColor(Color.argb(40, 255, 255, 255));
    }

    void setCovers(List<Bitmap> list) {
        covers.clear();
        paints.clear();
        covers.addAll(list);
        for (Bitmap b : covers) {
            Paint p = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.FILTER_BITMAP_FLAG);
            p.setShader(new BitmapShader(b, Shader.TileMode.CLAMP, Shader.TileMode.CLAMP));
            paints.add(p);
        }
        overrides.clear();
        start = SystemClock.uptimeMillis();
        invalidate();
    }

    boolean hasCovers() { return covers.size() >= 4; }

    @Override
    protected void onDraw(Canvas c) {
        int W = getWidth(), H = getHeight();
        c.drawColor(background);
        if (covers.isEmpty()) return;
        long now = SystemClock.uptimeMillis();
        float t = (now - start) / 1000f;
        float tile = H / 3.4f, gap = tile * 0.09f, pitch = tile + gap, radius = tile * 0.025f;

        c.save();
        c.rotate(-7, W / 2f, H / 2f);
        float ox = t * SPEED, oy = t * SPEED * 0.35f;
        int c0 = (int) Math.floor(ox / pitch), r0 = (int) Math.floor(oy / pitch);
        float fx = ox - c0 * pitch, fy = oy - r0 * pitch;
        int cols = (int) (W * 1.3f / pitch) + 3, rows = (int) (H * 1.5f / pitch) + 3;
        float left = -W * 0.15f - pitch, top = -H * 0.25f - pitch;

        if (flipStart < 0 && now - start > FLIP_EVERY_MS && rng.nextInt(1000) < 8) {
            flipStart = now;
            flipCol = c0 + 2 + rng.nextInt(Math.max(1, cols - 4));
            flipRow = r0 + 1 + rng.nextInt(Math.max(1, rows - 3));
            flipTo = rng.nextInt(covers.size());
        }
        float flip = flipStart < 0 ? -1 : Math.min(1, (now - flipStart) / (float) FLIP_MS);

        for (int row = 0; row < rows; row++) {
            for (int col = 0; col < cols; col++) {
                int gc = col + c0, gr = row + r0;      // grid cell, stays with its cover as it drifts
                float x = left + col * pitch - fx, y = top + row * pitch - fy + ((gc & 1) == 0 ? 0 : pitch * 0.5f);
                int idx = coverAt(gc, gr);
                float sx = 1;
                if (flip >= 0 && gc == flipCol && gr == flipRow) {
                    sx = Math.abs((float) Math.cos(Math.PI * flip));
                    if (flip >= 0.5f) idx = flipTo;
                }
                r.set(x + tile * (1 - sx) / 2, y, x + tile * (1 + sx) / 2, y + tile);
                Bitmap b = covers.get(idx);
                m.setRectToRect(new RectF(0, 0, b.getWidth(), b.getHeight()), r, Matrix.ScaleToFit.FILL);
                Paint p = paints.get(idx);
                p.getShader().setLocalMatrix(m);
                c.drawRoundRect(r, radius, radius, p);
                c.drawRoundRect(r, radius, radius, edge);
            }
        }
        if (flip >= 1) {
            overrides.put(key(flipCol, flipRow), flipTo);
            flipStart = -1;
        }
        c.restore();

        // Soft darkening at the bottom for the label.
        shade.setShader(new LinearGradient(0, H * 0.55f, 0, H, 0, Color.argb(170, 0, 0, 0), Shader.TileMode.CLAMP));
        c.drawRect(0, H * 0.55f, W, H, shade);
        postInvalidateOnAnimation();
    }

    private int coverAt(int col, int row) {
        Integer o = overrides.get(key(col, row));
        if (o != null && o < covers.size()) return o;
        int h = col * 73856093 ^ row * 19349663;
        return Math.floorMod(h, covers.size());
    }

    private static long key(int col, int row) { return ((long) col << 32) ^ (row & 0xffffffffL); }
}
