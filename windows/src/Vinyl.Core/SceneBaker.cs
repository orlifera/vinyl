using SkiaSharp;
using static Vinyl.Core.Raster;

namespace Vinyl.Core;

/// An image placed on the plate (rect in plate points, y down).
public sealed record LayerImage(SKImage Image, SKRect PlateRect);

/// Record geometry in plate points (y down). The record is drawn in a 2r × 2r box centred on
/// `Center`, squashed vertically by `Squash` (the orthographic tilt), then rotated by `TiltDeg`
/// clockwise. The disc and label spin inside the squash; the sheen doesn't; the spindle stays upright.
public sealed record RecordGeometry(SKPoint Center, float R, float LabelR, float Squash, float TiltDeg,
                                    SKRect SpindleRect, bool Pin);

/// Static spindle/pin art with its drop shadow baked in. `Pad` is the extra margin (points) around
/// the spindle rect.
public sealed record SpindleArt(SKImage Image, float Pad);

/// Turns a scene's plates into ready-to-composite images. Windows has no Core Animation, so everything
/// the Mac app does with layer features is baked here instead:
///   • the sleeve homography + contact shadow (warped once per album, not per frame),
///   • the scene tint (CIMultiplyBlendMode) into sleeve and label art,
///   • the lighting overlay's multiply/screen blend into every static layer under it,
///   • a light/shade overlay standing in for that blend over the spinning record.
/// Only the record spin stays live.
public sealed class SceneBaker
{
    public readonly SceneID Id;
    public readonly SceneConfig Config;
    public readonly ScenePlates Plates;
    public readonly bool HideBackground;
    /// Pixels per plate point for baked layers.
    public readonly float Scale;
    public readonly PlateSpace Space;

    public LayerImage? Background { get; private set; }
    /// Plinth, or the photo cut-out when the background is hidden.
    public LayerImage? Turntable { get; private set; }
    public IReadOnlyList<LayerImage> Foregrounds { get; private set; } = Array.Empty<LayerImage>();
    /// Normal-blend lighting, drawn above everything (Turntable scene, "normal" photo plates).
    public LayerImage? LightingOverlay { get; private set; }
    /// Stand-in for the lighting blend over the record (directly above it, below the stack).
    public LayerImage? RecordShade { get; private set; }
    public RecordGeometry Record { get; }
    public SKImage Sheen { get; }
    public SpindleArt Spindle { get; }
    public double Vignette { get; }
    public double Grain { get; }

    private readonly SKColor? tint;
    private readonly PlateImage? multiplyLighting;

    public SceneBaker(SceneID id, SceneConfig config, ScenePlates plates, bool hideBackground, float scale)
    {
        Id = id; Config = config; Plates = plates; HideBackground = hideBackground; Scale = scale;
        Space = new PlateSpace(config.Aspect ?? 16.0 / 9.0);
        tint = config.Tint?.MultiplyColor();

        var light = hideBackground ? null : plates.Lighting;
        if (light != null && plates.LightingBlend != LightingBlend.Normal) multiplyLighting = light;

        if (!hideBackground) Background = Bake(plates.Background, new SKRect(0, 0, 1, 1));
        if (hideBackground && plates.Cutout != null) Turntable = Bake(plates.Cutout.Image, plates.Cutout.Frame);
        else if (plates.Plinth != null) Turntable = Bake(plates.Plinth.Image, plates.Plinth.Frame);
        Foregrounds = plates.Foregrounds.Select(f => Bake(f.Image, f.Frame)).ToArray();
        if (light != null && plates.LightingBlend == LightingBlend.Normal)
            LightingOverlay = new LayerImage(light.Image, Space.Rect(light.Frame));

        Record = MakeRecordGeometry(config.Record);
        Sheen = MakeSheen(Record, Math.Min(2, scale));
        Spindle = MakeSpindle(Record);
        if (multiplyLighting != null) RecordShade = MakeRecordShade(Record, multiplyLighting, plates.LightingBlend);

        Vignette = hideBackground ? 0 : config.Vignette ?? 0.2;
        Grain = hideBackground ? 0 : config.Grain ?? 0.5;
    }

    /// Plate layer at `Scale`, with the lighting blend applied.
    private LayerImage Bake(SKImage image, SKRect normalizedFrame)
    {
        var rect = Space.Rect(normalizedFrame);
        int w = Math.Max(1, (int)Math.Ceiling(rect.Width * Scale)), h = Math.Max(1, (int)Math.Ceiling(rect.Height * Scale));
        SKImage outImage;
        if (w == image.Width && h == image.Height) outImage = image;
        else
        {
            using var surface = Surface(w, h);
            surface.Canvas.DrawImage(image, SKRect.Create(0, 0, w, h), HighQuality, null);
            outImage = surface.Snapshot();
        }
        if (multiplyLighting != null)
        {
            var lit = ApplyLighting(outImage, rect, multiplyLighting, Plates.LightingBlend);
            if (!ReferenceEquals(outImage, image)) outImage.Dispose();
            outImage = lit;
        }
        return new LayerImage(outImage, rect);
    }

    private static SKSurface Surface(int w, int h)
    {
        var s = SKSurface.Create(new SKImageInfo(w, h, SKColorType.Rgba8888, SKAlphaType.Premul))
                ?? throw new InvalidOperationException($"couldn't create a {w}×{h} surface");
        s.Canvas.Clear(SKColors.Transparent);
        return s;
    }

    // MARK: - Lighting

    /// The lighting image resampled onto a layer's pixel grid (premultiplied RGBA bytes).
    private byte[] LightingPixels(int w, int h, SKRect layerRect, PlateImage light)
    {
        using var surface = Surface(w, h);
        var c = surface.Canvas;
        c.Scale(w / layerRect.Width, h / layerRect.Height);
        c.Translate(-layerRect.Left, -layerRect.Top);
        c.DrawImage(light.Image, Space.Rect(light.Frame), Raster.Linear, null);
        c.Flush();
        var info = new SKImageInfo(w, h, SKColorType.Rgba8888, SKAlphaType.Premul);
        var bytes = new byte[w * h * 4];
        unsafe
        {
            fixed (byte* p = bytes) surface.ReadPixels(info, (IntPtr)p, w * 4, 0, 0);
        }
        return bytes;
    }

    private unsafe SKImage ApplyLighting(SKImage layer, SKRect rect, PlateImage light, LightingBlend blend)
    {
        int w = layer.Width, h = layer.Height;
        var L = LightingPixels(w, h, rect, light);
        using var bmp = ToBitmap(layer);
        nint basePtr = bmp.GetPixels();
        int rowBytes = bmp.RowBytes;
        Parallel.For(0, h, y =>
        {
            byte* p = (byte*)basePtr + (long)y * rowBytes;
            int o = y * w * 4;
            for (int x = 0; x < w; x++, p += 4, o += 4)
            {
                if (p[3] == 0) continue;
                float sa = L[o + 3] / 255f;
                for (int k = 0; k < 3; k++)
                {
                    float d = p[k] / 255f;            // premultiplied by the layer's alpha
                    float s = L[o + k] / 255f;        // premultiplied by the light's alpha
                    float a = p[3] / 255f;
                    float v = blend switch
                    {
                        // CIMultiplyBlendMode over opaque content: D·(S + 1 − Sa).
                        LightingBlend.Multiply => d * (s + 1 - sa),
                        // Screen: S + D − S·D, per unit of layer alpha.
                        LightingBlend.Screen => d + a * s - d * s,
                        _ => SoftLight(d, a, s, sa),
                    };
                    p[k] = (byte)Math.Clamp((int)MathF.Round(v * 255), 0, p[3]);
                }
            }
        });
        bmp.NotifyPixelsChanged();
        return SKImage.FromBitmap(bmp.Copy());
    }

    private static float SoftLight(float dPremul, float da, float sPremul, float sa)
    {
        if (da <= 0) return 0;
        float d = dPremul / da;
        float s = sa > 0 ? sPremul / sa : 0.5f;
        float b = s <= 0.5f
            ? d - (1 - 2 * s) * d * (1 - d)
            : d + (2 * s - 1) * ((d <= 0.25f ? ((16 * d - 12) * d + 4) * d : MathF.Sqrt(d)) - d);
        return (d * (1 - sa) + b * sa) * da;
    }

    /// Over the record, the blend becomes plain black (darken) or white (lighten) at the light's
    /// strength, masked to the record ellipse. Exact for grey light; the record is near-black and
    /// its label already carries the scene tint, so colour shifts are negligible.
    private LayerImage MakeRecordShade(RecordGeometry rec, PlateImage light, LightingBlend blend)
    {
        float r = rec.R + 2;
        var rect = new SKRect(rec.Center.X - r, rec.Center.Y - r, rec.Center.X + r, rec.Center.Y + r);
        float s = Math.Min(Scale, 1.5f);
        int w = (int)Math.Ceiling(rect.Width * s), h = (int)Math.Ceiling(rect.Height * s);
        var L = LightingPixels(w, h, rect, light);
        float rx = rec.R, ry = rec.R * rec.Squash;
        float cos = MathF.Cos(-rec.TiltDeg * MathF.PI / 180), sin = MathF.Sin(-rec.TiltDeg * MathF.PI / 180);
        var img = Pixels(w, h, (x, y) =>
        {
            float px = rect.Left + (x + 0.5f) / s - rec.Center.X, py = rect.Top + (y + 0.5f) / s - rec.Center.Y;
            float lx = px * cos - py * sin, ly = px * sin + py * cos;
            float e = MathF.Sqrt((lx / rx) * (lx / rx) + (ly / ry) * (ly / ry));
            float mask = Math.Clamp((1 - e) * ry * s + 0.5f, 0, 1);
            if (mask <= 0) return (0f, 0f, 0f, 0f);
            int o = (y * w + x) * 4;
            float sa = L[o + 3] / 255f;
            float lr = L[o] / 255f, lg = L[o + 1] / 255f, lb = L[o + 2] / 255f;
            if (blend == LightingBlend.Multiply)
            {
                float f = Luma(lr + 1 - sa, lg + 1 - sa, lb + 1 - sa);
                float a = Math.Clamp(1 - f, 0, 1) * mask;
                return (0f, 0f, 0f, a);
            }
            if (blend == LightingBlend.Screen)
            {
                float a = Math.Clamp(Luma(lr, lg, lb), 0, 1) * mask;
                return (a, a, a, a);
            }
            float l = sa > 0 ? Luma(lr, lg, lb) / sa : 0.5f;
            float dark = Math.Max(0, 0.5f - l) * sa * mask, bright = Math.Max(0, l - 0.5f) * 0.5f * sa * mask;
            return dark >= bright ? (0f, 0f, 0f, dark) : (bright, bright, bright, bright);
        });
        return new LayerImage(img, rect);
    }

    // MARK: - Sleeves

    public const float SleeveLocal = 1000;

    /// The sleeve warped onto its four corners, with tint, falloff, gloss and contact shadow.
    public LayerImage Sleeve(QuadConfig q, SKImage art) => BakeQuad(q, art, Scale);

    public LayerImage? MainSleeve(SKImage art) => Config.Sleeve == null ? null : Sleeve(Config.Sleeve, art);

    public LayerImage StackSleeve(int i, SKImage art) => Sleeve(Config.Stack![i], art);

    private LayerImage BakeQuad(QuadConfig q, SKImage art, float scale)
    {
        if (q.Corners.Length != 4) throw new ArgumentException("a quad needs four corners");
        var pts = q.Corners.Select(Space.Point).ToArray();             // TL, TR, BR, BL
        var H = Homography.Map(SleeveLocal, SleeveLocal, pts);
        bool shadow = q.Shadow ?? true;

        // CA shadow: radius 22, offset (10, −16) in the y-up local space = (10, 16) toward the bottom edge.
        float side = (Dist(pts[0], pts[1]) + Dist(pts[1], pts[2]) + Dist(pts[2], pts[3]) + Dist(pts[3], pts[0])) / 4 / SleeveLocal;
        float sigma = 11 * side;
        var shadowPts = new[] { new SKPoint(10, 16), new SKPoint(SleeveLocal + 10, 16),
                                new SKPoint(SleeveLocal + 10, SleeveLocal + 16), new SKPoint(10, SleeveLocal + 16) }
            .Select(p => H.MapPoint(p)).ToArray();

        var bounds = BoundsOf(pts);
        if (shadow) bounds.Union(BoundsOf(shadowPts));
        float margin = (shadow ? sigma * 3 : 0) + 2;
        bounds = new SKRect(MathF.Floor(bounds.Left - margin), MathF.Floor(bounds.Top - margin),
                            MathF.Ceiling(bounds.Right + margin), MathF.Ceiling(bounds.Bottom + margin));

        using var surface = Surface((int)Math.Ceiling(bounds.Width * scale), (int)Math.Ceiling(bounds.Height * scale));
        var c = surface.Canvas;
        c.Scale(scale);
        c.Translate(-bounds.Left, -bounds.Top);

        if (shadow)
        {
            using var path = new SKPath();
            path.AddPoly(shadowPts, close: true);
            using var blur = SKMaskFilter.CreateBlur(SKBlurStyle.Normal, Math.Max(0.1f, sigma));
            using var p = new SKPaint { IsAntialias = true, Color = White(0, 0.5), MaskFilter = blur };
            c.DrawPath(path, p);
        }

        c.Save();
        c.Concat(H);
        var local = SKRect.Create(0, 0, SleeveLocal, SleeveLocal);
        c.ClipRect(local, SKClipOperation.Intersect, true);
        using (var p = new SKPaint { IsAntialias = true })
            c.DrawImage(art, AspectFillSource(art), local, HighQuality, p);

        if (tint is { } t)
        {
            using var p = new SKPaint { Color = t, BlendMode = SKBlendMode.Multiply };
            c.DrawRect(local, p);
        }
        if (q.Falloff is { } f && f > 0)
        {
            using var shader = SKShader.CreateLinearGradient(new SKPoint(0, 0.3f * SleeveLocal), new SKPoint(SleeveLocal, 0.7f * SleeveLocal),
                new[] { White(1, f * 0.25), White(0, 0), White(0, f) }, new[] { 0f, 0.4f, 1f }, SKShaderTileMode.Clamp);
            using var p = new SKPaint { Shader = shader };
            c.DrawRect(local, p);
        }
        if (q.Gloss is { } g && g > 0)
        {
            var alphas = new[] { 0, 0.0, 0.22, 0.05, 0, 0.12, 0 };
            using var shader = SKShader.CreateLinearGradient(new SKPoint(0, 0), new SKPoint(SleeveLocal, SleeveLocal),
                alphas.Select(a => White(1, a * g)).ToArray(), new[] { 0f, 0.22f, 0.30f, 0.36f, 0.55f, 0.62f, 0.75f }, SKShaderTileMode.Clamp);
            using (var p = new SKPaint { Shader = shader }) c.DrawRect(local, p);
            using var sp = new SKPaint { Color = SKColors.White.WithAlpha(g * 0.7) };
            c.DrawImage(Sparkles.Value, local, HighQuality, sp);
        }
        c.Restore();
        c.Flush();

        var img = surface.Snapshot();
        if (multiplyLighting != null)
        {
            var lit = ApplyLighting(img, bounds, multiplyLighting, Plates.LightingBlend);
            img.Dispose();
            img = lit;
        }
        return new LayerImage(img, bounds);
    }

    private static float Dist(SKPoint a, SKPoint b) => SKPoint.Distance(a, b);

    private static SKRect BoundsOf(SKPoint[] pts) =>
        new(pts.Min(p => p.X), pts.Min(p => p.Y), pts.Max(p => p.X), pts.Max(p => p.Y));

    /// contentsGravity = resizeAspectFill: centre crop to a square.
    public static SKRect AspectFillSource(SKImage art, float aspect = 1)
    {
        float w = art.Width, h = art.Height;
        if (w / h > aspect) { float cw = h * aspect; return SKRect.Create((w - cw) / 2, 0, cw, h); }
        float ch = w / aspect;
        return SKRect.Create(0, (h - ch) / 2, w, ch);
    }

    /// A few star-shaped glints along the glossy band.
    private static readonly Lazy<SKImage> Sparkles = new(() => Image(500, 500, 2, ctx =>
    {
        var spots = new (float x, float y, float r)[] { (120, 330, 4), (175, 282, 2.5f), (238, 214, 5), (292, 170, 2), (340, 128, 3.5f), (205, 255, 1.8f) };
        foreach (var (x, y, r) in spots)
        {
            ctx.RadialGradient(new SKPoint(x, y), r * 2.2f, new[] { White(1, 0.9), White(1, 0) });
            ctx.SetStroke(White(1, 0.35));
            ctx.SetLineWidth(0.6f);
            ctx.StrokeLine(new(x - r * 3, y), new(x + r * 3, y));
            ctx.StrokeLine(new(x, y - r * 3), new(x, y + r * 3));
        }
    }));

    // MARK: - Record

    private RecordGeometry MakeRecordGeometry(RecordConfig rc)
    {
        float rx = (float)(rc.RadiusX * Space.Width), ry = (float)(rc.RadiusY * Space.Height);
        float r = rx;
        float labelR = r * (float)(rc.LabelRatio ?? 0.33);
        float squash = Math.Min(1, ry / rx);
        bool pin = squash < 0.995f;
        if (!pin) squash = 1;
        var c = Space.Point(rc.Center);
        // Spindle: a small upright pin at the projected centre.
        float sp = Math.Max(5, r * 0.022f);
        float pinH = pin ? sp * 2.4f : sp * 2;
        // CA anchor (0.5, sp/pinH) is measured from the bottom (y up): the pin reaches sp below the centre.
        var rect = pin ? new SKRect(c.X - sp, c.Y + sp - pinH, c.X + sp, c.Y + sp)
                       : new SKRect(c.X - sp, c.Y - sp, c.X + sp, c.Y + sp);
        return new RecordGeometry(c, r, labelR, squash, (float)(rc.TiltDeg ?? 0), rect, pin);
    }

    /// Circular album art for the label, with the scene tint multiplied in.
    public SKImage Label(SKImage art)
    {
        int n = (int)Math.Clamp(Math.Ceiling(Record.LabelR * 2 * Math.Max(Scale, 1)), 64, 1024);
        using var surface = Surface(n, n);
        var c = surface.Canvas;
        using (var clip = new SKPath())
        {
            clip.AddOval(SKRect.Create(0, 0, n, n));
            c.ClipPath(clip, SKClipOperation.Intersect, true);
        }
        using (var p = new SKPaint { IsAntialias = true })
            c.DrawImage(art, AspectFillSource(art), SKRect.Create(0, 0, n, n), HighQuality, p);
        if (tint is { } t)
        {
            using var p = new SKPaint { Color = t, BlendMode = SKBlendMode.Multiply };
            c.DrawRect(SKRect.Create(0, 0, n, n), p);
        }
        c.Flush();
        return surface.Snapshot();
    }

    /// Two opposing soft highlights; the light comes from the top-left. A CA conic gradient
    /// starting at the bottom and running counter-clockwise, masked to the grooves.
    private static SKImage MakeSheen(RecordGeometry rec, float scale)
    {
        int n = (int)Math.Ceiling(rec.R * 2 * Math.Max(1, scale));
        float r = rec.R, k = n / (2 * r);
        float outer = r - r * 0.015f, inner = rec.LabelR + r * 0.02f;
        float[] alphas = { 0, 0.0f, 0.13f, 0.02f, 0, 0, 0.0f, 0.09f, 0.015f, 0, 0 };
        float[] stops = { 0, 0.03f, 0.10f, 0.16f, 0.22f, 0.5f, 0.53f, 0.60f, 0.66f, 0.72f, 1 };
        return Pixels(n, n, (x, y) =>
        {
            float dx = (x + 0.5f) / k - r, dy = (y + 0.5f) / k - r;
            float d = MathF.Sqrt(dx * dx + dy * dy);
            float m = Math.Clamp((outer - d) * k + 0.5f, 0, 1) * Math.Clamp((d - inner) * k + 0.5f, 0, 1);
            if (m <= 0) return (0f, 0f, 0f, 0f);
            float t = MathF.Atan2(dx, dy) / (2 * MathF.PI);
            if (t < 0) t += 1;
            int i = 1;
            while (i < stops.Length - 1 && t > stops[i]) i++;
            float u = (t - stops[i - 1]) / Math.Max(1e-6f, stops[i] - stops[i - 1]);
            float a = (alphas[i - 1] + (alphas[i] - alphas[i - 1]) * Math.Clamp(u, 0, 1)) * m;
            return (a, a, a, a);
        });
    }

    private SpindleArt MakeSpindle(RecordGeometry rec)
    {
        // Shadow: opacity 0.5, radius 2, offset (1, −2) in y-up = 2 points down.
        const float pad = 6;
        var size = rec.SpindleRect.Size;
        float s = Math.Max(2, Scale) * 1.5f;
        using var art = rec.Pin ? PinImage() : SpindleImage();
        var img = Image(size.Width + 2 * pad, size.Height + 2 * pad, s, ctx =>
        {
            var dst = SKRect.Create(pad, pad, size.Width, size.Height);
            using var shadow = SKImageFilter.CreateDropShadow(1, 2, 1, 1, White(0, 0.5));
            using var p = new SKPaint { IsAntialias = true, ImageFilter = shadow };
            ctx.Canvas.DrawImage(art, dst, HighQuality, p);
        });
        return new SpindleArt(img, pad);
    }

    /// Side view of the spindle for perspective scenes.
    private static SKImage PinImage() => Image(20, 24, 3, ctx =>
    {
        using (var p = RoundedRect(SKRect.Create(3, 0, 14, 22), 7, 5)) ctx.ClipPath(p);
        ctx.LinearGradient(new(3, 0), new(17, 0), new[] { White(0.45), White(1), White(0.6), White(0.3) });
    });

    private static SKImage SpindleImage() => Image(40, 40, 2, ctx =>
    {
        ctx.ClipEllipse(SKRect.Create(0, 0, 40, 40));
        ctx.RadialGradient(new(14, 13), 26, new[] { White(1), White(0.62), White(0.35) });
    });

    // MARK: - Grain

    public const int GrainTilePixels = 256;

    /// Static film grain: one small noise tile, repeated. Balanced light/dark specks at
    /// low alpha so it adds texture without shifting the overall brightness.
    public static readonly Lazy<SKImage> GrainTile = new(() =>
    {
        var rng = new SplitMix(0x5eed);
        const int n = GrainTilePixels;
        var data = new (float, float, float, float)[n * n];
        for (int i = 0; i < n * n; i++)
        {
            // Roughly gaussian (sum of uniforms), centered on 0.
            double u = ((double)(rng.NextUInt() % 1000) + (double)(rng.NextUInt() % 1000) + (double)(rng.NextUInt() % 1000)) / 3000 - 0.5;
            double a = Math.Min(1, Math.Abs(u) * 2) * 0.09;   // premultiplied alpha
            double v = u > 0 ? a : 0;                         // white or black speck
            data[i] = ((float)v, (float)v, (float)v, (float)a);
        }
        return Pixels(n, n, (x, y) => data[y * n + x]);
    });

    // MARK: - Layout

    /// Aspect-fill the plate into a W×H view, keeping the focal point as centered as possible
    /// without exposing the plate's edges. Returns (scale, offsetX, offsetY) in view units.
    public static (double s, double ox, double oy) Fit(PlateSpace space, double[]? focalPoint, double W, double H)
    {
        double pw = space.Width, ph = space.Height;
        double s = Math.Max(W / pw, H / ph);
        double sw = pw * s, sh = ph * s;
        var f = focalPoint ?? new[] { 0.5, 0.5 };
        double ox = Math.Min(0, Math.Max(W - sw, W / 2 - f[0] * sw));
        double oy = Math.Min(0, Math.Max(H - sh, H / 2 - f[1] * sh));
        return (s, ox, oy);
    }
}
