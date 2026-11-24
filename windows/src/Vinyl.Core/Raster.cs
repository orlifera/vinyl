using SkiaSharp;

namespace Vinyl.Core;

/// Raster helpers: the Skia counterpart of the Mac app's `Raster` (CoreGraphics) helpers.
public static class Raster
{
    /// Per-pixel image. `body` returns premultiplied RGBA in 0...1. Rows are top-down.
    public static unsafe SKImage Pixels(int width, int height, Func<int, int, (float r, float g, float b, float a)> body)
    {
        using var bmp = PixelsBitmap(width, height, body);
        return SKImage.FromBitmap(bmp);
    }

    public static unsafe SKBitmap PixelsBitmap(int width, int height, Func<int, int, (float r, float g, float b, float a)> body)
    {
        var bmp = new SKBitmap(new SKImageInfo(width, height, SKColorType.Rgba8888, SKAlphaType.Premul));
        nint basePtr = bmp.GetPixels();
        int rowBytes = bmp.RowBytes;
        Parallel.For(0, height, y =>
        {
            byte* p = (byte*)basePtr + (long)y * rowBytes;
            for (int x = 0; x < width; x++)
            {
                var (r, g, b, a) = body(x, y);
                p[0] = ToByte(r); p[1] = ToByte(g); p[2] = ToByte(b); p[3] = ToByte(a);
                p += 4;
            }
        });
        bmp.NotifyPixelsChanged();
        return bmp;
    }

    /// Swift's UInt8(max(0, min(255, v * 255))) truncates toward zero.
    public static byte ToByte(float v)
    {
        float f = v * 255f;
        if (!(f > 0)) return 0;
        return f >= 255 ? (byte)255 : (byte)f;
    }

    /// Vector drawing in a top-left-origin (y down) context measured in points.
    public static SKImage Image(float width, float height, float scale, Action<Ctx> body)
    {
        int w = (int)Math.Ceiling(width * scale), h = (int)Math.Ceiling(height * scale);
        using var surface = SKSurface.Create(new SKImageInfo(w, h, SKColorType.Rgba8888, SKAlphaType.Premul))
                            ?? throw new InvalidOperationException($"couldn't create a {w}×{h} surface");
        var canvas = surface.Canvas;
        canvas.Clear(SKColors.Transparent);
        canvas.Scale(scale);
        body(new Ctx(canvas));
        canvas.Flush();
        return surface.Snapshot();
    }

    public static SKBitmap ToBitmap(SKImage image)
    {
        var bmp = new SKBitmap(new SKImageInfo(image.Width, image.Height, SKColorType.Rgba8888, SKAlphaType.Premul));
        if (!image.ReadPixels(bmp.Info, bmp.GetPixels(), bmp.RowBytes, 0, 0))
            throw new InvalidOperationException("ReadPixels failed");
        return bmp;
    }

    public static readonly SKSamplingOptions HighQuality = new(SKCubicResampler.Mitchell);
    public static readonly SKSamplingOptions Linear = new(SKFilterMode.Linear, SKMipmapMode.Linear);

    // MARK: Colour space (Core Image works in linear light)

    private static readonly float[] ToLinearLut = Enumerable.Range(0, 256).Select(i => SrgbToLinear(i / 255f)).ToArray();

    public static float SrgbToLinear(float c) =>
        c <= 0.04045f ? c / 12.92f : MathF.Pow((c + 0.055f) / 1.055f, 2.4f);

    public static float LinearToSrgb(float c)
    {
        if (c <= 0) return 0;
        if (c >= 1) return 1;
        return c <= 0.0031308f ? c * 12.92f : 1.055f * MathF.Pow(c, 1 / 2.4f) - 0.055f;
    }

    /// Linear-light, premultiplied float RGBA.
    public sealed class FloatImage
    {
        public readonly int Width, Height;
        public readonly float[] Px;
        public FloatImage(int w, int h) { Width = w; Height = h; Px = new float[w * h * 4]; }
    }

    public static unsafe FloatImage ToLinear(SKImage image, SKRectI? crop = null)
    {
        using var bmp = ToBitmap(image);
        var r = crop ?? new SKRectI(0, 0, image.Width, image.Height);
        var f = new FloatImage(r.Width, r.Height);
        nint basePtr = bmp.GetPixels();
        int rowBytes = bmp.RowBytes;
        Parallel.For(0, r.Height, y =>
        {
            byte* p = (byte*)basePtr + (long)(y + r.Top) * rowBytes + r.Left * 4;
            int o = y * r.Width * 4;
            for (int x = 0; x < r.Width; x++, p += 4, o += 4)
            {
                float a = p[3] / 255f;
                f.Px[o + 3] = a;
                if (a <= 0) continue;
                if (p[3] == 255)
                {
                    f.Px[o] = ToLinearLut[p[0]]; f.Px[o + 1] = ToLinearLut[p[1]]; f.Px[o + 2] = ToLinearLut[p[2]];
                }
                else
                {
                    f.Px[o] = SrgbToLinear(Math.Min(1, p[0] / 255f / a)) * a;
                    f.Px[o + 1] = SrgbToLinear(Math.Min(1, p[1] / 255f / a)) * a;
                    f.Px[o + 2] = SrgbToLinear(Math.Min(1, p[2] / 255f / a)) * a;
                }
            }
        });
        return f;
    }

    public static unsafe SKImage FromLinear(FloatImage f)
    {
        using var bmp = new SKBitmap(new SKImageInfo(f.Width, f.Height, SKColorType.Rgba8888, SKAlphaType.Premul));
        nint basePtr = bmp.GetPixels();
        int rowBytes = bmp.RowBytes;
        Parallel.For(0, f.Height, y =>
        {
            byte* p = (byte*)basePtr + (long)y * rowBytes;
            int o = y * f.Width * 4;
            for (int x = 0; x < f.Width; x++, p += 4, o += 4)
            {
                float a = Math.Clamp(f.Px[o + 3], 0, 1);
                if (a <= 0) { p[0] = p[1] = p[2] = p[3] = 0; continue; }
                p[0] = Round255(LinearToSrgb(f.Px[o] / a) * a);
                p[1] = Round255(LinearToSrgb(f.Px[o + 1] / a) * a);
                p[2] = Round255(LinearToSrgb(f.Px[o + 2] / a) * a);
                p[3] = Round255(a);
            }
        });
        bmp.NotifyPixelsChanged();
        return SKImage.FromBitmap(bmp);
    }

    private static byte Round255(float v) => (byte)Math.Clamp((int)MathF.Round(v * 255), 0, 255);

    /// Gaussian blur in linear light that keeps the image size (edges clamped), like CIGaussianBlur.
    public static SKImage Blur(SKImage image, double radius)
    {
        var f = ToLinear(image);
        GaussianBlur(f, (float)radius);
        return FromLinear(f);
    }

    public static void GaussianBlur(FloatImage f, float sigma)
    {
        if (sigma <= 0) return;
        int r = (int)Math.Ceiling(sigma * 3);
        var k = new float[2 * r + 1];
        float sum = 0;
        for (int i = -r; i <= r; i++) { k[i + r] = MathF.Exp(-(i * i) / (2 * sigma * sigma)); sum += k[i + r]; }
        for (int i = 0; i < k.Length; i++) k[i] /= sum;
        int w = f.Width, h = f.Height;
        var tmp = new float[f.Px.Length];
        Parallel.For(0, h, y =>
        {
            for (int x = 0; x < w; x++)
            {
                float a0 = 0, a1 = 0, a2 = 0, a3 = 0;
                for (int i = -r; i <= r; i++)
                {
                    int sx = Math.Clamp(x + i, 0, w - 1);
                    int o = (y * w + sx) * 4;
                    float kk = k[i + r];
                    a0 += f.Px[o] * kk; a1 += f.Px[o + 1] * kk; a2 += f.Px[o + 2] * kk; a3 += f.Px[o + 3] * kk;
                }
                int d = (y * w + x) * 4;
                tmp[d] = a0; tmp[d + 1] = a1; tmp[d + 2] = a2; tmp[d + 3] = a3;
            }
        });
        Parallel.For(0, w, x =>
        {
            for (int y = 0; y < h; y++)
            {
                float a0 = 0, a1 = 0, a2 = 0, a3 = 0;
                for (int i = -r; i <= r; i++)
                {
                    int sy = Math.Clamp(y + i, 0, h - 1);
                    int o = (sy * w + x) * 4;
                    float kk = k[i + r];
                    a0 += tmp[o] * kk; a1 += tmp[o + 1] * kk; a2 += tmp[o + 2] * kk; a3 += tmp[o + 3] * kk;
                }
                int d = (y * w + x) * 4;
                f.Px[d] = a0; f.Px[d + 1] = a1; f.Px[d + 2] = a2; f.Px[d + 3] = a3;
            }
        });
    }

    /// Rec. 709 luma, as CIColorControls uses for saturation 0.
    public static float Luma(float r, float g, float b) => 0.2125f * r + 0.7154f * g + 0.0721f * b;

    public static float MeanLuma(FloatImage f)
    {
        double sum = 0;
        for (int i = 0; i < f.Px.Length; i += 4) sum += Luma(f.Px[i], f.Px[i + 1], f.Px[i + 2]);
        return (float)(sum / (f.Width * (double)f.Height));
    }

    // MARK: Fonts

    private static readonly string[] Families = { "Segoe UI", "Helvetica Neue", "Helvetica", "Arial" };

    public static SKTypeface Typeface(SKFontStyleWeight weight)
    {
        foreach (var fam in Families)
        {
            var tf = SKTypeface.FromFamilyName(fam, weight, SKFontStyleWidth.Normal, SKFontStyleSlant.Upright);
            if (tf != null && string.Equals(tf.FamilyName, fam, StringComparison.OrdinalIgnoreCase)) return tf;
        }
        return SKTypeface.FromFamilyName(null, weight, SKFontStyleWidth.Normal, SKFontStyleSlant.Upright) ?? SKTypeface.Default;
    }

    public static SKColor Rgb(double r, double g, double b, double a = 1) =>
        new((byte)Math.Round(Math.Clamp(r, 0, 1) * 255), (byte)Math.Round(Math.Clamp(g, 0, 1) * 255),
            (byte)Math.Round(Math.Clamp(b, 0, 1) * 255), (byte)Math.Round(Math.Clamp(a, 0, 1) * 255));

    public static SKColor White(double w, double a = 1) => Rgb(w, w, w, a);

    public static SKColor WithAlpha(this SKColor c, double a) => c.WithAlpha((byte)Math.Round(Math.Clamp(a, 0, 1) * 255));

    /// NSColor.blended(withFraction:of:).
    public static SKColor Blend(SKColor a, double t, SKColor b) => new(
        (byte)Math.Round(a.Red + (b.Red - a.Red) * t), (byte)Math.Round(a.Green + (b.Green - a.Green) * t),
        (byte)Math.Round(a.Blue + (b.Blue - a.Blue) * t), (byte)Math.Round(a.Alpha + (b.Alpha - a.Alpha) * t));

    public static SKRect Ellipse(SKPoint c, float rx, float ry) => new(c.X - rx, c.Y - ry, c.X + rx, c.Y + ry);
    public static SKRect Circle(SKPoint c, float r) => Ellipse(c, r, r);

    public static SKPath Quad(SKPoint a, SKPoint b, SKPoint c, SKPoint d)
    {
        var p = new SKPath();
        p.MoveTo(a); p.LineTo(b); p.LineTo(c); p.LineTo(d); p.Close();
        return p;
    }

    public static SKPath RoundedRect(SKRect r, float rx, float ry)
    {
        var p = new SKPath();
        p.AddRoundRect(r, rx, ry);
        return p;
    }

    public static SKRect Inset(this SKRect r, float dx, float dy) => new(r.Left + dx, r.Top + dy, r.Right - dx, r.Bottom - dy);
}

/// A CoreGraphics-flavoured drawing context over an SKCanvas (y down, points). Keeps the CG
/// graphics state Skia doesn't have (fill/stroke colour, line style, blend mode, shadow).
public sealed class Ctx
{
    public readonly SKCanvas Canvas;

    private sealed class State
    {
        public SKColor Fill = SKColors.Black, Stroke = SKColors.Black;
        public float LineWidth = 1;
        public SKStrokeCap Cap = SKStrokeCap.Butt;
        public SKStrokeJoin Join = SKStrokeJoin.Miter;
        public SKBlendMode Blend = SKBlendMode.SrcOver;
        public (float w, float h, float blur, SKColor color)? Shadow;
        public State Clone() => (State)MemberwiseClone();
    }

    private State s = new();
    private readonly Stack<State> stack = new();

    public Ctx(SKCanvas canvas) { Canvas = canvas; }

    public void Save() { stack.Push(s.Clone()); Canvas.Save(); }
    public void Restore() { s = stack.Pop(); Canvas.Restore(); }

    public void Translate(float x, float y) => Canvas.Translate(x, y);
    public void Scale(float x, float y) => Canvas.Scale(x, y);
    public void Rotate(float radians) => Canvas.RotateRadians(radians);

    public void ClipRect(SKRect r) => Canvas.ClipRect(r, SKClipOperation.Intersect, true);
    public void ClipPath(SKPath p) => Canvas.ClipPath(p, SKClipOperation.Intersect, true);
    public void ClipEllipse(SKRect r) { using var p = new SKPath(); p.AddOval(r); ClipPath(p); }

    public void SetFill(SKColor c) => s.Fill = c;
    public void SetStroke(SKColor c) => s.Stroke = c;
    public void SetLineWidth(float w) => s.LineWidth = w;
    public void SetLineCap(SKStrokeCap c) => s.Cap = c;
    public void SetLineJoin(SKStrokeJoin j) => s.Join = j;
    public void SetBlend(SKBlendMode m) => s.Blend = m;

    /// CG shadow: offset and blur are in device pixels with y up, unaffected by the CTM
    /// (so a positive height moves the shadow up the image, exactly as on the Mac).
    public void SetShadow(float w, float h, float blur, SKColor color) => s.Shadow = (w, h, blur, color);
    public void ClearShadow() => s.Shadow = null;

    private SKPaint Paint(SKColor color, bool stroke)
    {
        var p = new SKPaint
        {
            IsAntialias = true,
            Color = color,
            BlendMode = s.Blend,
            Style = stroke ? SKPaintStyle.Stroke : SKPaintStyle.Fill,
            StrokeWidth = s.LineWidth,
            StrokeCap = s.Cap,
            StrokeJoin = s.Join,
        };
        if (s.Shadow is { } sh && sh.color.Alpha > 0) p.ImageFilter = ShadowFilter(sh.w, sh.h, sh.blur, sh.color);
        return p;
    }

    private SKImageFilter ShadowFilter(float w, float h, float blur, SKColor color)
    {
        var m = Canvas.TotalMatrix;
        float a = m.ScaleX, b = m.SkewX, c = m.SkewY, d = m.ScaleY;
        float det = a * d - b * c;
        if (Math.Abs(det) < 1e-9f) det = 1;
        // Device vector, y down.
        float vx = w, vy = -h;
        float lx = (d * vx - b * vy) / det;
        float ly = (-c * vx + a * vy) / det;
        float sigma = blur / 2 / MathF.Sqrt(Math.Abs(det));
        return SKImageFilter.CreateDropShadow(lx, ly, sigma, sigma, color);
    }

    public void FillRect(SKRect r) { using var p = Paint(s.Fill, false); Canvas.DrawRect(r, p); }
    public void FillEllipse(SKRect r) { using var p = Paint(s.Fill, false); Canvas.DrawOval(r, p); }
    public void FillPath(SKPath path) { using var p = Paint(s.Fill, false); Canvas.DrawPath(path, p); }
    public void StrokePath(SKPath path) { using var p = Paint(s.Stroke, true); Canvas.DrawPath(path, p); }
    public void StrokeEllipse(SKRect r) { using var p = Paint(s.Stroke, true); Canvas.DrawOval(r, p); }

    public void StrokeLine(SKPoint a, SKPoint b)
    {
        using var path = new SKPath();
        path.MoveTo(a); path.LineTo(b);
        StrokePath(path);
    }

    /// Fills the whole clip with `color` (CG fill of a large rect).
    public void FillClip(SKColor color) { using var p = Paint(color, false); Canvas.DrawPaint(p); }

    public void DrawImage(SKImage image, SKRect rect, float opacity = 1)
    {
        using var p = new SKPaint { IsAntialias = true, BlendMode = s.Blend, Color = SKColors.White.WithAlpha((byte)Math.Round(opacity * 255)) };
        Canvas.DrawImage(image, rect, Raster.HighQuality, p);
    }

    /// Fills the clip with a linear gradient, extended before and after (CG drawsBefore/AfterEndLocation).
    public void LinearGradient(SKPoint from, SKPoint to, SKColor[] colors, float[]? locations = null)
    {
        using var shader = SKShader.CreateLinearGradient(from, to, colors, locations, SKShaderTileMode.Clamp);
        using var p = new SKPaint { IsAntialias = true, Shader = shader, BlendMode = s.Blend };
        Canvas.DrawPaint(p);
    }

    /// Radial gradient from `center`, extended after the end (CG drawsAfterEndLocation).
    public void RadialGradient(SKPoint center, float radius, SKColor[] colors, float[]? locations = null, bool extend = true)
    {
        using var shader = SKShader.CreateRadialGradient(center, Math.Max(radius, 0.001f), colors, locations,
            extend ? SKShaderTileMode.Clamp : SKShaderTileMode.Decal);
        using var p = new SKPaint { IsAntialias = true, Shader = shader, BlendMode = s.Blend };
        Canvas.DrawPaint(p);
    }

    // MARK: Text (NSAttributedString-style: `at` is the top-left of the line box)

    private static float Advance(string str, SKFont font, float kern) =>
        font.MeasureText(str) + kern * new System.Globalization.StringInfo(str).LengthInTextElements;

    private void DrawKerned(string str, float x, float top, SKFont font, SKColor color, float kern)
    {
        float baseline = top - font.Metrics.Ascent;
        using var p = new SKPaint { IsAntialias = true, Color = color, BlendMode = s.Blend };
        if (kern == 0) { Canvas.DrawText(str, x, baseline, font, p); return; }
        var e = System.Globalization.StringInfo.GetTextElementEnumerator(str);
        while (e.MoveNext())
        {
            var ch = (string)e.Current;
            Canvas.DrawText(ch, x, baseline, font, p);
            x += font.MeasureText(ch) + kern;
        }
    }

    public void Text(string str, SKPoint center, float size, SKFontStyleWeight weight, SKColor color, float kern = 0)
    {
        using var font = new SKFont(Raster.Typeface(weight), size) { Subpixel = true, Edging = SKFontEdging.Antialias };
        float w = Advance(str, font, kern), h = font.Spacing;
        DrawKerned(str, center.X - w / 2 + kern / 2, center.Y - h / 2, font, color, kern);
    }

    /// Stamped text: dark letters with a light lower edge.
    public void Engrave(string str, SKRect rect, float size, float kern = 0) =>
        Engrave(str, new SKPoint(rect.MidX, rect.MidY), size, kern, centered: true);

    public void Engrave(string str, SKPoint at, float size, float kern = 0, bool centered = false)
    {
        using var font = new SKFont(Raster.Typeface(SKFontStyleWeight.SemiBold), size) { Subpixel = true, Edging = SKFontEdging.Antialias };
        float w = Advance(str, font, kern), h = font.Spacing;
        var o = centered ? new SKPoint(at.X - w / 2 + kern / 2, at.Y - h / 2) : at;
        DrawKerned(str, o.X, o.Y + 1, font, Raster.White(1, 0.45), kern);
        DrawKerned(str, o.X, o.Y, font, Raster.White(0.1, 0.6), kern);
    }
}

public static class Noise
{
    public static float Hash(int x, int y)
    {
        unchecked
        {
            uint h = (uint)(x * 374_761_393 + y * 668_265_263);
            h = (h ^ (h >> 13)) * 1_274_126_177u;
            h ^= h >> 16;
            return (h & 0xFFFFFF) / (float)0xFFFFFF;
        }
    }

    /// Smooth value noise in 0...1.
    public static float Value(float x, float y)
    {
        float xf = MathF.Floor(x), yf = MathF.Floor(y);
        int xi = (int)xf, yi = (int)yf;
        float tx = x - xf, ty = y - yf;
        float u = tx * tx * (3 - 2 * tx), v = ty * ty * (3 - 2 * ty);
        float a = Hash(xi, yi), b = Hash(xi + 1, yi), c = Hash(xi, yi + 1), d = Hash(xi + 1, yi + 1);
        return (a + (b - a) * u) + ((c + (d - c) * u) - (a + (b - a) * u)) * v;
    }
}

public struct SplitMix
{
    private ulong state;
    public SplitMix(ulong seed) { state = seed; }

    public ulong NextUInt()
    {
        unchecked
        {
            state += 0x9E37_79B9_7F4A_7C15;
            ulong z = state;
            z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9;
            z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB;
            return z ^ (z >> 31);
        }
    }

    public float Next(double lo, double hi) => (float)(lo + (hi - lo) * (NextUInt() % 1_000_000) / 1_000_000.0);
}

public static class Homography
{
    /// Matrix mapping the rect (0,0)-(width,height) onto quad q = [p(0,0), p(w,0), p(w,h), p(0,h)].
    public static SKMatrix Map(double width, double height, SKPoint[] q)
    {
        double x0 = q[0].X, y0 = q[0].Y, x1 = q[1].X, y1 = q[1].Y;
        double x2 = q[2].X, y2 = q[2].Y, x3 = q[3].X, y3 = q[3].Y;
        double a, b, c, d, e, f, g, h;
        double sx = x0 - x1 + x2 - x3, sy = y0 - y1 + y2 - y3;
        if (Math.Abs(sx) < 1e-9 && Math.Abs(sy) < 1e-9)
        {
            a = x1 - x0; b = x3 - x0; c = x0;
            d = y1 - y0; e = y3 - y0; f = y0;
            g = 0; h = 0;
        }
        else
        {
            double dx1 = x1 - x2, dx2 = x3 - x2, dy1 = y1 - y2, dy2 = y3 - y2;
            double den = dx1 * dy2 - dx2 * dy1;
            g = (sx * dy2 - dx2 * sy) / den;
            h = (dx1 * sy - sx * dy1) / den;
            a = x1 - x0 + g * x1; b = x3 - x0 + h * x3; c = x0;
            d = y1 - y0 + g * y1; e = y3 - y0 + h * y3; f = y0;
        }
        // Unit square -> local size.
        a /= width; d /= width; g /= width;
        b /= height; e /= height; h /= height;
        return new SKMatrix((float)a, (float)b, (float)c, (float)d, (float)e, (float)f, (float)g, (float)h, 1);
    }
}
