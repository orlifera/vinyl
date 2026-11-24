using SkiaSharp;
using static Vinyl.Core.Raster;

namespace Vinyl.Core;

/// A plate image plus where it sits on the plate (normalized, y down).
public sealed record PlateImage(SKImage Image, SKRect Frame);

public enum LightingBlend { Normal, Multiply, SoftLight, Screen }

/// Everything a scene needs to render. Built procedurally until real photo plates exist.
public sealed class ScenePlates
{
    public required SKImage Background { get; init; }
    public PlateImage? Plinth { get; init; }
    public IReadOnlyList<PlateImage> Foregrounds { get; init; } = Array.Empty<PlateImage>();
    public PlateImage? Lighting { get; init; }
    public required SKImage RecordTexture { get; init; }
    public required SKImage PlaceholderLabel { get; init; }
    public required SKImage PlaceholderSleeve { get; init; }
    /// Turntable cut-out used instead of `Plinth` when the background is hidden.
    public PlateImage? Cutout { get; init; }
    /// How `Lighting` is composited.
    public LightingBlend LightingBlend { get; init; } = LightingBlend.Normal;
    /// True when built from the user's photo plates.
    public bool IsPhoto { get; init; }
}

public static partial class PlaceholderPlates
{
    private static readonly object Gate = new();
    /// Only the current scene's plates are kept (they're large).
    private static (SceneID id, ScenePlates plates)? cache;

    public static ScenePlates Plates(SceneID id, SceneConfig config)
    {
        lock (Gate)
        {
            if (cache is { } c && c.id == id) return c.plates;
            cache = null;
            var p = PhotoPlates(id, config) ?? Placeholder(id, config);
            cache = (id, p);
            return p;
        }
    }

    /// Forget cached plates (files were added or replaced).
    public static void Invalidate() { lock (Gate) cache = null; }

    private static ScenePlates Placeholder(SceneID id, SceneConfig config) => id switch
    {
        SceneID.Turntable => Turntable(config),
        SceneID.ListeningRoom => Desk(config, night: false),
        _ => Desk(config, night: true),
    };

    /// Real plates from the scene folder, if there's a background.png.
    private static ScenePlates? PhotoPlates(SceneID id, SceneConfig config)
    {
        var bg = SceneAssets.Image(id, "background.png");
        if (bg == null) return null;
        var full = new SKRect(0, 0, 1, 1);
        var fg = SceneAssets.Image(id, "foreground.png");
        var light = SceneAssets.Image(id, "lighting_overlay.png");
        var cut = SceneAssets.Image(id, "turntable_only.png");
        var blend = (config.LightingBlend ?? "multiply") switch
        {
            "softLight" => LightingBlend.SoftLight,
            "screen" => LightingBlend.Screen,
            "normal" => LightingBlend.Normal,
            _ => LightingBlend.Multiply,
        };
        return new ScenePlates
        {
            Background = bg,
            Foregrounds = fg == null ? Array.Empty<PlateImage>() : new[] { new PlateImage(fg, full) },
            Lighting = light == null ? null : new PlateImage(light, full),
            RecordTexture = SharedRecordTexture,
            PlaceholderLabel = SharedLabel,
            PlaceholderSleeve = SharedSleeve,
            Cutout = cut == null ? null : new PlateImage(cut, full),
            LightingBlend = blend,
            IsPhoto = true,
        };
    }

    private static readonly Lazy<SKImage> recordTexture = new(() => RecordTexture(0.33));
    private static readonly Lazy<SKImage> label = new(PlaceholderLabel);
    private static readonly Lazy<SKImage> sleeve = new(PlaceholderSleeve);
    public static SKImage SharedRecordTexture => recordTexture.Value;
    public static SKImage SharedLabel => label.Value;
    public static SKImage SharedSleeve => sleeve.Value;

    /// Darker blank sleeves for the After Hours stack while history is empty.
    private static readonly Lazy<SKImage[]> stackPlaceholders = new(() =>
    {
        var tones = new (float, float, float)[] { (0.62f, 0.50f, 0.36f), (0.20f, 0.24f, 0.30f), (0.74f, 0.70f, 0.62f), (0.45f, 0.20f, 0.14f) };
        return tones.Select(t => Pixels(256, 256, (x, y) =>
        {
            float g = Noise.Value(x * 0.5f, y * 0.5f) * 0.03f;
            float edge = Math.Min(Math.Min(x, 255 - x), Math.Min(y, 255 - y)) < 2 ? 0.04f : 0;
            return (t.Item1 + g + edge, t.Item2 + g + edge, t.Item3 + g + edge, 1f);
        })).ToArray();
    });

    public static SKImage StackPlaceholder(int i) => stackPlaceholders.Value[i % stackPlaceholders.Value.Length];

    // MARK: - Turntable (top-down)

    public const float PlateW = 1920;
    public const float PlateH = 1080;

    private static ScenePlates Turntable(SceneConfig config)
    {
        var rc = config.Record;
        var recordCenter = new SKPoint((float)(rc.Center[0] * PlateW), (float)(rc.Center[1] * PlateH));
        float recordR = (float)(rc.RadiusX * PlateW);

        // Plinth geometry, plate points, y down.
        var plinthRect = SKRect.Create(634, 119, 902, 842);
        const float shadowPad = 80;
        var plinthFrame = plinthRect.Inset(-shadowPad, -shadowPad);

        var plinth = new PlateImage(DrawPlinth(plinthRect, plinthFrame, recordCenter, recordR), Normalized(plinthFrame));
        var armFrame = SKRect.Create(1080, 70, 500, 800);
        var foreground = new PlateImage(DrawTonearm(armFrame), Normalized(armFrame));
        var lighting = new PlateImage(BlindsLighting(), new SKRect(0, 0, 1, 1));

        return new ScenePlates
        {
            Background = WoodTable(),
            Plinth = plinth,
            Foregrounds = new[] { foreground },
            Lighting = lighting,
            RecordTexture = SharedRecordTexture,
            PlaceholderLabel = SharedLabel,
            PlaceholderSleeve = SharedSleeve,
        };
    }

    public static SKRect Normalized(SKRect r) => new(r.Left / PlateW, r.Top / PlateH, r.Right / PlateW, r.Bottom / PlateH);

    /// Honey-colored wood planks, per-pixel.
    private static SKImage WoodTable()
    {
        const int w = 2560, h = 1440;
        float s = PlateW / w;          // pixel -> plate points
        const float plankH = 230;
        return Pixels(w, h, (x, y) =>
        {
            float px = x * s, py = y * s;
            int plank = (int)MathF.Floor((py + 40) / plankH);
            float seed = Noise.Hash(plank, 17);
            float local = (py + 40) - plank * plankH;
            // Boards are staggered, so each plank has its own grain origin.
            float warp = 9 * MathF.Sin(px * 0.0019f + seed * 6.3f) + 4 * MathF.Sin(px * 0.0061f + seed * 2.1f)
                         + 6 * Noise.Value(px * 0.004f, py * 0.02f + seed * 50);
            float v = local + warp;
            float fine = MathF.Pow(0.5f + 0.5f * MathF.Sin(v * 0.55f + seed * 10), 8);
            float broad = 0.5f + 0.5f * MathF.Sin(v * 0.07f + seed * 3);
            float streak = Noise.Value(px * 0.012f, py * 0.9f + seed * 9);
            float pore = Noise.Value(px * 0.25f, py * 2.5f);
            float shade = 1 - (fine * 0.10f + broad * 0.07f + streak * 0.08f + pore * 0.035f);
            shade *= 0.94f + 0.12f * seed;
            if (local < 1.6f) shade *= 0.55f; else if (local < 3.2f) shade *= 0.82f;
            // Big soft falloff so the table isn't flat.
            float nx = px / PlateW - 0.55f, ny = py / PlateH - 0.45f;
            shade *= 1 - 0.25f * (nx * nx + ny * ny);
            return (0.80f * shade, 0.56f * shade, 0.31f * shade, 1f);
        });
    }

    private static SKImage DrawPlinth(SKRect rect, SKRect frame, SKPoint platterCenter, float platterR)
    {
        const float scale = 2;
        using var linen = Pixels((int)(rect.Width * scale), (int)(rect.Height * scale), (x, y) =>
        {
            float fx = x, fy = y;
            float warp = Noise.Value(fx * 0.9f, fy * 0.06f), weft = Noise.Value(fx * 0.06f, fy * 0.9f);
            float fine = Noise.Value(fx * 0.5f, fy * 0.5f);
            float v = 0.93f + 0.05f * warp + 0.05f * weft - 0.03f * fine;
            return (0.90f * v, 0.87f * v, 0.81f * v, 1f);
        });
        return Image(frame.Width, frame.Height, scale, ctx =>
        {
            ctx.Translate(-frame.Left, -frame.Top);
            using var body = RoundedRect(rect, 30, 30);

            // Soft drop shadow (light from top-left).
            ctx.Save();
            ctx.SetShadow(22, 30, 50, White(0, 0.55));
            ctx.SetFill(White(0.85)); ctx.FillPath(body);
            ctx.Restore();

            ctx.Save();
            ctx.ClipPath(body);
            ctx.DrawImage(linen, rect);
            // Edge bevel: lighter top-left, darker bottom-right.
            ctx.LinearGradient(new SKPoint(rect.Left, rect.Top), new SKPoint(rect.Right, rect.Bottom),
                new[] { White(1, 0.10), White(0, 0.0), White(0, 0.10) });
            ctx.Restore();
            using (var edge = RoundedRect(rect.Inset(1, 1), 29, 29))
            {
                ctx.SetStroke(White(1, 0.35)); ctx.SetLineWidth(2); ctx.StrokePath(edge);
            }

            // Platter: brushed aluminum rim peeking out from under the record.
            SKRect C(float r) => Circle(platterCenter, r);
            ctx.Save();
            ctx.SetShadow(6, 10, 18, White(0, 0.45));
            ctx.SetFill(White(0.62)); ctx.FillEllipse(C(platterR + 14));
            ctx.Restore();
            ctx.Save();
            ctx.ClipEllipse(C(platterR + 14));
            var rim = C(platterR + 14);
            ctx.LinearGradient(new SKPoint(rim.Left, rim.Top), new SKPoint(rim.Right, rim.Bottom),
                new[] { White(0.93), White(0.66), White(0.85), White(0.55) });
            ctx.Restore();
            ctx.SetFill(White(0.30)); ctx.FillEllipse(C(platterR + 5));

            // Engraved badge, bottom-left.
            var badge = SKRect.Create(rect.Left + 64, rect.Bottom - 70, 132, 34);
            using var badgePath = RoundedRect(badge, 4, 4);
            ctx.Save();
            ctx.SetShadow(1, 2, 3, White(0, 0.4));
            ctx.SetFill(Rgb(0.72, 0.58, 0.34)); ctx.FillPath(badgePath);
            ctx.Restore();
            ctx.Save();
            ctx.ClipPath(badgePath);
            ctx.LinearGradient(new SKPoint(badge.Left, badge.Top), new SKPoint(badge.Right, badge.Bottom),
                new[] { White(1, 0.35), White(1, 0), White(0, 0.2) });
            ctx.Restore();
            ctx.Engrave("VINYL", badge, 17, 6);

            // Speed knob, bottom-right: wood collar + brass cap.
            var knob = new SKPoint(rect.Right - 78, rect.Bottom - 80);
            SKRect K(float r) => Circle(knob, r);
            ctx.Save();
            ctx.SetShadow(5, 8, 10, White(0, 0.5));
            ctx.SetFill(Rgb(0.42, 0.26, 0.14));
            ctx.FillEllipse(K(36));
            ctx.Restore();
            ctx.Save();
            ctx.ClipEllipse(K(25));
            ctx.RadialGradient(new SKPoint(knob.X - 8, knob.Y - 9), 34, new[] { Rgb(0.98, 0.88, 0.62), Rgb(0.70, 0.53, 0.27) });
            ctx.Restore();
            ctx.SetStroke(White(0.15, 0.7)); ctx.SetLineWidth(3);
            ctx.StrokeLine(new SKPoint(knob.X, knob.Y - 6), new SKPoint(knob.X - 12, knob.Y - 20));
            ctx.Engrave("33", new SKPoint(knob.X - 64, knob.Y - 44), 12);
            ctx.Engrave("45", new SKPoint(knob.X + 36, knob.Y - 44), 12);

            // Arm rest post.
            var rest = new SKPoint(rect.Right - 70, platterCenter.Y + 40);
            ctx.Save();
            ctx.SetShadow(4, 6, 6, White(0, 0.5));
            ctx.SetFill(White(0.25));
            ctx.FillEllipse(SKRect.Create(rest.X - 12, rest.Y - 12, 24, 24));
            ctx.Restore();
        });
    }

    /// Silver S-shaped tonearm. Drawn in plate points (y down) offset by `frame`.
    private static SKImage DrawTonearm(SKRect frame) => Image(frame.Width, frame.Height, 2, ctx =>
    {
        ctx.Translate(-frame.Left, -frame.Top);
        var pivot = new SKPoint(1440, 250);
        var head = new SKPoint(1236, 728);

        using var arm = new SKPath();
        arm.MoveTo(1448, 200);
        arm.LineTo(pivot);
        arm.CubicTo(1462, 400, 1428, 520, 1385, 600);
        arm.CubicTo(1345, 675, 1290, 706, head.X, head.Y);

        // Pivot base.
        ctx.Save();
        ctx.SetShadow(10, 14, 14, White(0, 0.45));
        ctx.SetFill(White(0.70)); ctx.FillEllipse(Circle(pivot, 50));
        ctx.Restore();
        ctx.Save(); ctx.ClipEllipse(Circle(pivot, 50));
        ctx.LinearGradient(new SKPoint(pivot.X - 50, pivot.Y - 50), new SKPoint(pivot.X + 50, pivot.Y + 50), new[] { White(0.97), White(0.62) });
        ctx.Restore();
        ctx.SetFill(White(0.35)); ctx.FillEllipse(Circle(pivot, 30));
        ctx.Save(); ctx.ClipEllipse(Circle(pivot, 26));
        ctx.RadialGradient(new SKPoint(pivot.X - 8, pivot.Y - 8), 34, new[] { White(1), White(0.58) });
        ctx.Restore();

        // Counterweight behind the pivot.
        var cw = SKRect.Create(1418, 112, 58, 76);
        using var cwPath = RoundedRect(cw, 10, 10);
        ctx.Save();
        ctx.SetShadow(10, 14, 12, White(0, 0.45));
        ctx.SetFill(White(0.6)); ctx.FillPath(cwPath);
        ctx.Restore();
        ctx.Save(); ctx.ClipPath(cwPath);
        ctx.LinearGradient(new SKPoint(cw.Left, cw.MidY), new SKPoint(cw.Right, cw.MidY),
            new[] { White(0.55), White(0.98), White(0.75), White(0.45) });
        ctx.Restore();
        for (float gy = cw.Top + 14; gy < cw.Bottom - 8; gy += 9)
        {
            ctx.SetStroke(White(0.3, 0.35)); ctx.SetLineWidth(1);
            ctx.StrokeLine(new SKPoint(cw.Left + 2, gy), new SKPoint(cw.Right - 2, gy));
        }

        // Arm tube: shadow, body, highlight.
        ctx.SetLineCap(SKStrokeCap.Round); ctx.SetLineJoin(SKStrokeJoin.Round);
        ctx.Save();
        ctx.SetShadow(16, 22, 14, White(0, 0.42));
        ctx.SetLineWidth(14); ctx.SetStroke(White(0.55)); ctx.StrokePath(arm);
        ctx.Restore();
        ctx.SetLineWidth(10); ctx.SetStroke(White(0.80)); ctx.StrokePath(arm);
        ctx.Save(); ctx.Translate(-2, -2);
        ctx.SetLineWidth(3); ctx.SetStroke(White(1, 0.95)); ctx.StrokePath(arm);
        ctx.Restore();

        // Headshell, aligned to the arm's final tangent.
        float angle = MathF.Atan2(head.Y - 706, head.X - 1290);
        ctx.Save();
        ctx.Translate(head.X, head.Y); ctx.Rotate(angle);
        ctx.SetShadow(12, 18, 10, White(0, 0.45));
        using (var shell = RoundedRect(SKRect.Create(-6, -20, 64, 40), 6, 6))
        {
            ctx.SetFill(White(0.14)); ctx.FillPath(shell);
        }
        ctx.ClearShadow();
        // Finger lift.
        ctx.SetStroke(White(0.85)); ctx.SetLineWidth(5);
        ctx.StrokeLine(new SKPoint(20, -20), new SKPoint(26, -46));
        ctx.SetFill(White(0.3)); ctx.FillRect(SKRect.Create(4, -12, 44, 4));
        ctx.Restore();
    });

    /// Sun through blinds: diagonal light/shadow bands plus a soft vignette.
    /// Low-res on purpose; the upscale softens the edges.
    private static SKImage BlindsLighting()
    {
        const int w = 960, h = 540;
        const float a = 0.62f;  // band angle (radians)
        float ca = MathF.Cos(a), sa = MathF.Sin(a);
        static float Smooth(float e0, float e1, float v)
        {
            float k = Math.Max(0, Math.Min(1, (v - e0) / (e1 - e0))); return k * k * (3 - 2 * k);
        }
        return Pixels(w, h, (x, y) =>
        {
            float px = x * 2f, py = y * 2f;   // plate points
            float d = px * ca - py * sa;
            float t = (d / 190) % 1;      // truncatingRemainder
            float tt = t < 0 ? t + 1 : t;
            float light = Smooth(0.0f, 0.16f, tt) * (1 - Smooth(0.50f, 0.70f, tt));
            // Window-shaped envelope: bands strongest through the middle.
            float ex = px / 1920 - 0.45f, ey = py / 1080 - 0.45f;
            float env = Math.Max(0, 1 - 1.4f * (ex * ex + ey * ey));
            float vignette = Math.Min(1, 0.9f * (ex * ex * 1.2f + ey * ey * 1.6f));
            // Shadow (black) where not lit; warm glow where lit.
            float shadowA = (1 - light) * 0.20f * env + vignette * 0.30f;
            float glowA = light * 0.12f * env;
            float aOut = Math.Min(1, shadowA + glowA);
            if (!(aOut > 0.0005f)) return (0f, 0f, 0f, 0f);
            // Premultiplied: glow color warm white; shadow black.
            return (1.0f * glowA, 0.92f * glowA, 0.78f * glowA, aOut);
        });
    }

    /// Flat black vinyl with concentric grooves. Rotated as a whole; never redrawn.
    public static SKImage RecordTexture(double labelRatio)
    {
        const int n = 1800;
        float c = n / 2f;
        float label = (float)labelRatio;
        float[] gaps = { 0.52f, 0.63f, 0.74f, 0.85f };
        return Pixels(n, n, (x, y) =>
        {
            float dx = x + 0.5f - c, dy = y + 0.5f - c;
            float r = MathF.Sqrt(dx * dx + dy * dy) / c;
            if (r > 1) return (0f, 0f, 0f, 0f);
            float edgeA = Math.Min(1, (1 - r) * c / 1.2f);
            float v;
            if (r > 0.985f) v = 0.09f;                 // rolled edge
            else if (r > 0.955f) v = 0.065f;           // lead-in, smooth
            else if (r > label + 0.035f)
            {
                int ring = (int)(r * 700);
                v = 0.048f + 0.022f * Noise.Hash(ring, 3) + 0.006f * MathF.Sin(r * 2600);
                foreach (var g in gaps) if (Math.Abs(r - g) < 0.0045f) v = 0.035f;
            }
            else v = 0.04f;                            // lead-out area, smooth
            // Tiny dust specks break the rotational symmetry a little.
            if (Noise.Hash(x, unchecked(y * 7)) > 0.99985f) v += 0.25f;
            v *= edgeA;
            return (v, v, v, edgeA);
        });
    }

    /// Stand-in record label until album art arrives.
    public static SKImage PlaceholderLabel() => Image(500, 500, 2, ctx =>
    {
        var r = SKRect.Create(0, 0, 500, 500);
        ctx.ClipEllipse(r);
        ctx.SetFill(Rgb(0.62, 0.16, 0.12)); ctx.FillRect(r);
        ctx.RadialGradient(new SKPoint(200, 180), 330, new[] { White(1, 0.10), White(0, 0.18) });
        ctx.SetStroke(Rgb(0.95, 0.86, 0.68, 0.85));
        ctx.SetLineWidth(3); ctx.StrokeEllipse(r.Inset(22, 22));
        ctx.SetLineWidth(1.5f); ctx.StrokeEllipse(r.Inset(34, 34));
        var cream = Rgb(0.97, 0.90, 0.74);
        ctx.Text("VINYL", new SKPoint(250, 140), 54, SKFontStyleWeight.Bold, cream, 10);
        ctx.Text("33⅓ RPM", new SKPoint(250, 360), 26, SKFontStyleWeight.Medium, cream, 4);
        ctx.Text("SIDE A", new SKPoint(110, 252), 18, SKFontStyleWeight.SemiBold, cream, 3);
    });

    /// Plain dark sleeve shown when nothing is playing.
    public static SKImage PlaceholderSleeve()
    {
        const int n = 1024;
        return Pixels(n, n, (x, y) =>
        {
            float fx = x / (float)n, fy = y / (float)n;
            float grain = Noise.Value(x * 0.6f, y * 0.6f) * 0.025f;
            float edge = Math.Min(Math.Min(fx, 1 - fx), Math.Min(fy, 1 - fy));
            float wear = edge < 0.006f ? 0.05f : 0;
            float light = 0.03f * (1 - fx) * (1 - fy);
            float v = 0.11f + grain + wear + light;
            return (v, v * 0.97f, v * 0.95f, 1f);
        });
    }

    /// Debug (VINYL_DUMP_PLATES): write all scenes' plates to `dir` as PNGs.
    public static void Dump(string dir)
    {
        Directory.CreateDirectory(dir);
        void Write(SKImage img, string name)
        {
            using var data = img.Encode(SKEncodedImageFormat.Png, 100);
            using var f = File.Create(System.IO.Path.Combine(dir, name + ".png"));
            data.SaveTo(f);
        }
        foreach (var id in SceneIDs.All)
        {
            Invalidate();
            var p = Plates(id, SceneConfig.Load(id));
            Write(p.Background, $"{id.RawValue()}-background");
            if (p.Lighting != null) Write(p.Lighting.Image, $"{id.RawValue()}-lighting");
            if (p.Plinth != null) Write(p.Plinth.Image, $"{id.RawValue()}-plinth");
            for (int i = 0; i < p.Foregrounds.Count; i++) Write(p.Foregrounds[i].Image, $"{id.RawValue()}-foreground{i}");
        }
        Write(SharedRecordTexture, "record-texture");
        Write(SharedLabel, "placeholder-label");
        Write(SharedSleeve, "placeholder-sleeve");
        Invalidate();
    }
}
