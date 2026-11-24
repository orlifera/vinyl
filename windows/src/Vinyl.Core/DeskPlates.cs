using SkiaSharp;
using static Vinyl.Core.Raster;

namespace Vinyl.Core;

/// Drawn plates for the 3/4 front scenes (Listening Room, After Hours).
/// Plate points are 1920×1080, y down. Wood and plaster come from CC0 photo textures
/// (Assets/Textures, Poly Haven); everything else is drawn. Geometry matches
/// Assets/Scenes/{listening-room,after-hours}/scene.json.
public static partial class PlaceholderPlates
{
    /// Where the wall meets the desk.
    private const float DeskLine = 560;

    // Turntable.
    private static readonly (SKPoint l, SKPoint r) TtBack = (new(722, 566), new(1222, 566));
    private static readonly (SKPoint l, SKPoint r) TtFront = (new(696, 741), new(1250, 741));
    private const float TtLip = 8;            // cream front edge thickness
    private const float TtBaseBottom = 803;   // walnut base front face bottom
    private static readonly SKPoint PlatterC = new(901, 625);
    private const float PlatterRX = 183, PlatterRY = 76, PlatterH = 24;

    // Record stand (left). The sleeve's bottom edge sits in the groove.
    private static readonly (SKPoint l, SKPoint r) StandBack = (new(240, 732), new(652, 712));
    private static readonly (SKPoint l, SKPoint r) StandGroove = (new(239, 744), new(655, 724));
    private static readonly (SKPoint l, SKPoint r) StandFront = (new(237, 756), new(659, 736));
    private const float StandDepth = 46;      // front face height

    // Lamp (right).
    private const float LampX = 1640;
    private static readonly SKPoint Bulb = new(1640, 428);

    private static ScenePlates Desk(SceneConfig config, bool night)
    {
        var full = new SKRect(0, 0, 1, 1);
        var background = DeskBackground(config, night);

        var plinthFrame = SKRect.Create(640, 520, 680, 330);
        var plinth = new PlateImage(DeskTurntable(plinthFrame, night), Normalized(plinthFrame));

        var armFrame = SKRect.Create(940, 470, 340, 220);
        var arm = new PlateImage(DeskTonearm(armFrame), Normalized(armFrame));
        var lipFrame = SKRect.Create(200, 700, 500, 140);
        var lip = new PlateImage(StandLip(lipFrame, night), Normalized(lipFrame));

        var lighting = new PlateImage(LightingOverlay(night), full);
        return new ScenePlates
        {
            Background = background,
            Plinth = plinth,
            Foregrounds = new[] { arm, lip },
            Lighting = lighting,
            RecordTexture = SharedRecordTexture,
            PlaceholderLabel = SharedLabel,
            PlaceholderSleeve = SharedSleeve,
            LightingBlend = LightingBlend.Multiply,
        };
    }

    // MARK: - Palette

    private sealed record Palette(SKColor WallMid, SKColor WallDark, SKColor WallLit,
                                  (float r, float g, float b) WoodTint, SKColor Cream, SKColor CreamShade);

    private static Palette Pal(bool night) => night
        ? new Palette(Rgb(0.93, 0.68, 0.50), Rgb(0.44, 0.27, 0.16), Rgb(1.0, 0.82, 0.62),
                      (0.115f, 0.036f, 0.012f), Rgb(0.93, 0.84, 0.72), Rgb(0.70, 0.58, 0.46))
        : new Palette(Rgb(0.90, 0.86, 0.80), Rgb(0.66, 0.62, 0.57), Rgb(0.99, 0.96, 0.90),
                      (0.30f, 0.13f, 0.055f), Rgb(0.94, 0.91, 0.85), Rgb(0.74, 0.70, 0.64));

    // MARK: - Background

    private static SKImage DeskBackground(SceneConfig config, bool night)
    {
        var pal = Pal(night);
        const float W = PlateW, H = PlateH;
        using var desk = DeskImage(night);
        using var plaster = PlasterDetail();
        using var shadows = ContactShadows(config);

        return Image(W, H, 2, ctx =>
        {
            // Wall base: lit in the middle, dark toward the ceiling corners.
            var wall = SKRect.Create(0, 0, W, DeskLine);
            ctx.Save(); ctx.ClipRect(wall);
            ctx.SetFill(pal.WallDark); ctx.FillRect(wall);
            EllipseGlow(ctx, new(980, 520), 1300, 700, pal.WallMid, 1);
            if (plaster != null)
            {
                ctx.SetBlend(SKBlendMode.Multiply);
                ctx.DrawImage(plaster, SKRect.Create(0, 0, W, W * 0.6f));
                ctx.SetBlend(SKBlendMode.SrcOver);
            }
            if (night)
            {
                // Warm light from a source off to the left, raking across the lower wall.
                EllipseGlow(ctx, new(60, 470), 620, 380, pal.WallLit, 0.85, SKBlendMode.Screen);
                // Lamp halo.
                EllipseGlow(ctx, Bulb, 560, 520, Rgb(1, 0.72, 0.42), 0.75, SKBlendMode.Screen);
                EllipseGlow(ctx, Bulb, 220, 220, Rgb(1, 0.86, 0.62), 0.6, SKBlendMode.Screen);
            }
            else
            {
                EllipseGlow(ctx, new(300, 300), 900, 520, pal.WallLit, 0.7, SKBlendMode.Screen);
            }
            // Contact darkening where wall meets desk.
            ctx.ClipRect(SKRect.Create(0, DeskLine - 40, W, 40));
            ctx.LinearGradient(new(0, DeskLine - 40), new(0, DeskLine), new[] { Rgb(0, 0, 0, 0), Rgb(0, 0, 0, 0.28) });
            ctx.Restore();

            // Wall art.
            var frame = SKRect.Create(918, -40, 463, 277);
            if (night) BacklitFloral(ctx, frame); else MapPrint(ctx, frame);

            // Desk.
            ctx.Save();
            ctx.ClipRect(SKRect.Create(0, DeskLine, W, H - DeskLine));
            if (desk != null) ctx.DrawImage(desk, SKRect.Create(0, 0, W, H));
            else { ctx.SetFill(Rgb(0.42, 0.2, 0.09)); ctx.FillRect(SKRect.Create(0, DeskLine, W, H - DeskLine)); }
            // Back edge of the desk top catches a little light.
            ctx.SetFill(Rgb(1, 0.85, 0.7, night ? 0.16 : 0.22));
            ctx.FillRect(SKRect.Create(0, DeskLine, W, 2));
            if (night)
            {
                // Light from the left spilling onto the desk.
                EllipseGlow(ctx, new(20, 640), 420, 150, Rgb(1, 0.62, 0.32), 0.5, SKBlendMode.Screen);
                // Lamp pool + its reflection in the varnish.
                EllipseGlow(ctx, new(LampX, 640), 700, 190, Rgb(1, 0.6, 0.28), 0.55, SKBlendMode.Screen);
                EllipseGlow(ctx, new(LampX - 10, 720), 70, 190, Rgb(1, 0.78, 0.5), 0.30, SKBlendMode.Screen);
                EllipseGlow(ctx, new(820, 760), 900, 260, Rgb(1, 0.55, 0.25), 0.22, SKBlendMode.Screen);
            }
            else
            {
                EllipseGlow(ctx, new(600, 700), 1100, 260, Rgb(1, 0.95, 0.85), 0.35, SKBlendMode.Screen);
            }
            ctx.Restore();

            // Contact shadows of things standing on the desk (one blurred layer).
            ctx.DrawImage(shadows, SKRect.Create(0, 0, W, H));

            StandBackPart(ctx, night);
            Lamp(ctx, night);
        });
    }

    /// Walnut photo texture, graded and laid onto the desk plane in perspective.
    private static SKImage? DeskImage(bool night)
    {
        using var tex = LoadTexture("walnut.jpg");
        if (tex == null) return null;
        var pal = Pal(night);
        const float s = 2;
        float W = PlateW * s, H = PlateH * s;
        using var graded = Grade(tex, pal.WoodTint);
        // One tile stretched 3× along the grain (which runs left-right): no seams.
        float tw = graded.Width * 3, th = graded.Height;
        // Vanishing point straight above the plate center: far edge on the desk line,
        // near edge well below the plate.
        const float nearY = 1700;
        float k = nearY / DeskLine;
        float XNear(float xFar) => 960 + (xFar - 960) * k;
        var quad = new[]
        {
            new SKPoint(-300 * s, DeskLine * s), new SKPoint(2220 * s, DeskLine * s),
            new SKPoint(XNear(2220) * s, nearY * s), new SKPoint(XNear(-300) * s, nearY * s),
        };
        using var surface = SKSurface.Create(new SKImageInfo((int)W, (int)H, SKColorType.Rgba8888, SKAlphaType.Premul))!;
        var canvas = surface.Canvas;
        canvas.Clear(SKColors.Transparent);
        canvas.SetMatrix(Homography.Map(tw, th, quad));
        using var paint = new SKPaint { IsAntialias = true };
        canvas.DrawImage(graded, SKRect.Create(0, 0, tw, th), Raster.Linear, paint);
        canvas.Flush();
        return surface.Snapshot();
    }

    private static SKImage? LoadTexture(string file)
    {
        var path = SceneAssets.Texture(file);
        if (path == null) return null;
        using var bmp = SKBitmap.Decode(path);
        return bmp == null ? null : SKImage.FromBitmap(bmp.Copy());
    }

    /// Texture → wood of a given (linear) colour. The texture is normalised by its own
    /// average so any photo works; `gamma` &gt; 1 deepens the grain.
    private static SKImage Grade(SKImage tex, (float r, float g, float b) color, float gamma = 1.6f)
    {
        var f = ToLinear(tex);
        float k = 0.5f / Math.Max(0.01f, MeanLuma(f));
        float mid = MathF.Pow(0.5f, gamma);
        float cr = color.r / mid, cg = color.g / mid, cb = color.b / mid;
        Parallel.For(0, f.Height, y =>
        {
            for (int i = y * f.Width * 4, end = i + f.Width * 4; i < end; i += 4)
            {
                float v = MathF.Pow(Math.Max(0, k * Luma(f.Px[i], f.Px[i + 1], f.Px[i + 2])), gamma);
                f.Px[i] = cr * v; f.Px[i + 1] = cg * v; f.Px[i + 2] = cb * v; f.Px[i + 3] = 1;
            }
        });
        return FromLinear(f);
    }

    /// Grey detail centred on white (for multiply): 1 + (v/mean − 1)·strength.
    private static SKImage Detail(SKImage img, float strength, SKRectI? crop = null)
    {
        var f = ToLinear(img, crop);
        float k = strength / Math.Max(0.01f, MeanLuma(f));
        float b = 1 - strength;
        Parallel.For(0, f.Height, y =>
        {
            for (int i = y * f.Width * 4, end = i + f.Width * 4; i < end; i += 4)
            {
                float v = Math.Clamp(k * Luma(f.Px[i], f.Px[i + 1], f.Px[i + 2]) + b, 0, 1);
                f.Px[i] = v; f.Px[i + 1] = v; f.Px[i + 2] = v; f.Px[i + 3] = 1;
            }
        });
        return FromLinear(f);
    }

    /// Plaster photo texture as a near-white multiply layer (mottling, no colour).
    private static SKImage? PlasterDetail()
    {
        using var tex = LoadTexture("plaster.jpg");
        return tex == null ? null : Detail(tex, 0.35f);
    }

    // MARK: - Wall art

    private static SKRect PictureFrame(Ctx ctx, SKRect frame, SKColor matColor)
    {
        ctx.Save();
        ctx.SetShadow(6, 12, 18, Rgb(0, 0, 0, 0.45));
        ctx.SetFill(Rgb(0.22, 0.13, 0.07)); ctx.FillRect(frame);
        ctx.Restore();
        // Frame moulding: lit top/left, shaded bottom/right.
        ctx.Save(); ctx.ClipRect(frame);
        ctx.LinearGradient(new(frame.Left, frame.Top), new(frame.Right, frame.Bottom), new[] { Rgb(0.42, 0.27, 0.15), Rgb(0.20, 0.11, 0.06) });
        ctx.Restore();
        var mat = frame.Inset(12, 12);
        ctx.SetFill(matColor); ctx.FillRect(mat);
        // Mat bevel shadow along the top inner edge.
        ctx.Save(); ctx.ClipRect(mat);
        ctx.LinearGradient(new(0, mat.Top), new(0, mat.Top + 14), new[] { Rgb(0, 0, 0, 0.25), Rgb(0, 0, 0, 0) });
        ctx.Restore();
        return SKRect.Create(mat.Left + 50, mat.Top, mat.Width - 100, mat.Height - 52);
    }

    /// Dark floral still life with warm light bleeding around the frame (After Hours).
    private static void BacklitFloral(Ctx ctx, SKRect frame)
    {
        // Backlight glow on the wall behind the frame.
        ctx.Save();
        foreach (var (blur, a) in new[] { (120f, 0.9), (50f, 0.9), (18f, 0.8) })
        {
            ctx.SetShadow(0, 0, blur, Rgb(1, 0.74, 0.42, a));
            ctx.SetFill(Rgb(1, 0.7, 0.4));
            ctx.FillRect(frame.Inset(6, 6));
        }
        ctx.Restore();
        var pic = PictureFrame(ctx, frame, Rgb(0.80, 0.70, 0.56));

        ctx.Save(); ctx.ClipRect(pic);
        ctx.SetFill(Rgb(0.05, 0.04, 0.03)); ctx.FillRect(pic);
        EllipseGlow(ctx, new(pic.MidX - 30, pic.MidY - 10), pic.Width * 0.55f, pic.Height * 0.6f, Rgb(0.20, 0.14, 0.09), 1);
        var rng = new SplitMix(11);
        // Leaves.
        for (int i = 0; i < 26; i++)
        {
            float cx = pic.MidX + rng.Next(-150, 150);
            float cy = pic.MidY + rng.Next(-80, 70);
            ctx.Save(); ctx.Translate(cx, cy); ctx.Rotate(rng.Next(0, 6.28));
            float lr = 0.09f + rng.Next(0, 0.05);
            float lg = 0.15f + rng.Next(0, 0.06);
            ctx.SetFill(Rgb(lr, lg, 0.08, 0.9));
            ctx.FillEllipse(SKRect.Create(-22, -7, 44, 14));
            ctx.Restore();
        }
        // Blooms: overlapping petals with darker hearts.
        var colors = new[] { Rgb(0.66, 0.16, 0.13), Rgb(0.88, 0.80, 0.66), Rgb(0.80, 0.42, 0.18),
                             Rgb(0.52, 0.12, 0.22), Rgb(0.86, 0.60, 0.52), Rgb(0.93, 0.88, 0.80) };
        for (int i = 0; i < 22; i++)
        {
            var color = colors[i % colors.Length];
            float r = rng.Next(10, 26);
            float cx = pic.MidX + rng.Next(-150, 140);
            float cy = pic.MidY + rng.Next(-85, 30);
            for (int p = 0; p < 8; p++)
            {
                float a = p / 8f * 6.28f + rng.Next(0, 0.4);
                var pc = new SKPoint(cx + MathF.Cos(a) * r * 0.5f, cy + MathF.Sin(a) * r * 0.5f);
                EllipseGlow(ctx, pc, r * 0.7f, r * 0.7f, color, 0.75);
            }
            EllipseGlow(ctx, new(cx, cy), r * 0.4f, r * 0.4f, Rgb(0.15, 0.08, 0.03), 0.8);
        }
        // Grapes, lower right.
        for (int i = 0; i < 22; i++)
        {
            float cx = pic.Right - 90 + rng.Next(-30, 30);
            float cy = pic.Bottom - 55 + rng.Next(-22, 26);
            EllipseGlow(ctx, new(cx, cy), 9, 9, Rgb(0.80, 0.74, 0.30), 0.85);
            EllipseGlow(ctx, new(cx - 3, cy - 3), 3, 3, Rgb(1, 1, 0.8), 0.5);
        }
        // Varnish: aged and warm.
        ctx.SetBlend(SKBlendMode.Multiply);
        ctx.SetFill(Rgb(0.85, 0.70, 0.50)); ctx.FillRect(pic);
        ctx.SetBlend(SKBlendMode.SrcOver);
        ctx.Restore();
    }

    /// Framed Japanese-style map print (Listening Room).
    private static void MapPrint(Ctx ctx, SKRect frame)
    {
        var pic = PictureFrame(ctx, frame, Rgb(0.95, 0.93, 0.88));
        int pw = (int)(pic.Width * 2), ph = (int)(pic.Height * 2);
        using var map = Pixels(pw, ph, (x, y) =>
        {
            float fx = x, fy = y;
            float n = Noise.Value(fx * 0.006f, fy * 0.006f) * 0.7f + Noise.Value(fx * 0.02f, fy * 0.02f) * 0.3f;
            float diag = (fx / pw) * 0.8f + (fy / ph) * 0.5f;
            float land = n * 0.7f + diag * 0.45f;
            float paper = 0.97f - Noise.Value(fx * 0.3f, fy * 0.3f) * 0.05f;
            (float, float, float) c = land > 0.66f ? (land > 0.8f ? (0.72f, 0.70f, 0.52f) : (0.86f, 0.76f, 0.56f)) : (0.80f, 0.83f, 0.78f);
            if (Math.Abs(land - 0.66f) < 0.012f) c = (0.42f, 0.33f, 0.24f);
            if (x % 64 == 0 || y % 64 == 0) c = (c.Item1 * 0.85f, c.Item2 * 0.82f, c.Item3 * 0.80f);
            return (c.Item1 * paper, c.Item2 * paper * 0.97f, c.Item3 * paper * 0.9f, 1f);
        });
        ctx.DrawImage(map, pic);
        ctx.SetFill(Rgb(0.72, 0.14, 0.10, 0.9));
        ctx.FillRect(SKRect.Create(pic.Right - 34, pic.Bottom - 34, 20, 20));
    }

    // MARK: - Lamp: ribbed glass cloche on a brass base

    private static void Lamp(Ctx ctx, bool night)
    {
        const float cx = LampX;
        const float domeTop = 278, domeBottom = 536, halfW = 96;
        const float footY = 604, footRX = 70, footRY = 13;

        // Cord.
        ctx.SetStroke(Rgb(0.08, 0.06, 0.05)); ctx.SetLineWidth(3);
        using (var cord = new SKPath())
        {
            cord.MoveTo(cx + 50, footY - 2);
            cord.CubicTo(cx + 140, footY + 6, PlateW - 100, 584, PlateW + 10, 582);
            ctx.StrokePath(cord);
        }

        // Brass base: a flared stem and a round foot.
        var brass = new[] { Rgb(0.36, 0.24, 0.10), Rgb(0.86, 0.68, 0.38), Rgb(1.0, 0.90, 0.62), Rgb(0.62, 0.44, 0.20), Rgb(0.30, 0.19, 0.08) };
        var foot = SKRect.Create(cx - footRX, footY - footRY, 2 * footRX, 2 * footRY);
        ctx.Save();
        ctx.SetShadow(10, 6, 14, Rgb(0, 0, 0, 0.6));
        ctx.SetFill(Rgb(0.4, 0.28, 0.12));
        ctx.FillEllipse(foot);
        ctx.Restore();
        ctx.Save(); ctx.ClipEllipse(foot);
        ctx.LinearGradient(new(cx - footRX, 0), new(cx + footRX, 0), brass);
        ctx.Restore();
        using var stem = new SKPath();
        stem.MoveTo(cx - 15, domeBottom + 8);
        stem.LineTo(cx + 15, domeBottom + 8);
        stem.CubicTo(cx + 18, footY - 30, cx + footRX - 30, footY - 10, cx + footRX - 8, footY - 2);
        stem.LineTo(cx - footRX + 8, footY - 2);
        stem.CubicTo(cx - footRX + 30, footY - 10, cx - 18, footY - 30, cx - 15, domeBottom + 8);
        stem.Close();
        ctx.Save(); ctx.ClipPath(stem);
        ctx.LinearGradient(new(cx - footRX, 0), new(cx + footRX, 0), brass);
        if (night) EllipseGlow(ctx, new(cx - 4, domeBottom + 20), 26, 30, Rgb(1, 0.9, 0.6), 0.8, SKBlendMode.Screen);
        ctx.Restore();

        // Socket.
        ctx.SetFill(Rgb(0.12, 0.10, 0.08));
        ctx.FillRect(SKRect.Create(cx - 11, domeBottom - 40, 22, 48));

        // Bulb.
        if (night)
        {
            EllipseGlow(ctx, Bulb, 120, 140, Rgb(1, 0.85, 0.55), 0.9, SKBlendMode.Screen);
            EllipseGlow(ctx, Bulb, 46, 58, Rgb(1, 0.97, 0.85), 1);
            EllipseGlow(ctx, Bulb, 22, 34, Rgb(1, 1, 0.97), 1);
        }
        else
        {
            EllipseGlow(ctx, Bulb, 40, 52, Rgb(1, 1, 1), 0.6);
            ctx.SetStroke(Rgb(0.5, 0.4, 0.3, 0.6)); ctx.SetLineWidth(1);
            ctx.StrokeEllipse(SKRect.Create(Bulb.X - 30, Bulb.Y - 42, 60, 84));
        }

        // Glass dome: a tall cloche with a rounded top.
        using var dome = new SKPath();
        dome.MoveTo(cx - halfW + 10, domeBottom);
        dome.CubicTo(cx - halfW - 6, domeBottom - 50, cx - halfW, domeTop + halfW + 60, cx - halfW, domeTop + halfW);
        dome.ArcTo(Circle(new SKPoint(cx, domeTop + halfW), halfW), 180, 180, false);
        dome.CubicTo(cx + halfW, domeTop + halfW + 60, cx + halfW + 6, domeBottom - 50, cx + halfW - 10, domeBottom);
        dome.QuadTo(cx, domeBottom + 14, cx - halfW + 10, domeBottom);
        dome.Close();

        ctx.Save();
        ctx.ClipPath(dome);
        if (night)
        {
            ctx.SetFill(Rgb(1, 0.72, 0.40, 0.55)); ctx.FillRect(dome.Bounds);
            EllipseGlow(ctx, Bulb, 150, 210, Rgb(1, 0.85, 0.55), 1, SKBlendMode.Screen);
            EllipseGlow(ctx, new(cx, domeTop + 40), 120, 90, Rgb(1, 0.70, 0.40), 0.35, SKBlendMode.Screen);
        }
        else
        {
            ctx.SetFill(Rgb(1, 1, 1, 0.16)); ctx.FillRect(dome.Bounds);
        }
        // Ribs: vertical flutes following the dome's curvature.
        for (int i = 0; i < 22; i++)
        {
            float u = (i + 0.5f) / 22 * 2 - 1;
            using var curve = new SKPath();
            float topY = domeTop + halfW - MathF.Sqrt(Math.Max(0, 1 - u * u)) * halfW;
            curve.MoveTo(cx + u * halfW, topY);
            curve.LineTo(cx + u * (halfW - 8), domeBottom + 6);
            float edge = Math.Abs(u);
            ctx.SetStroke(Rgb(1, 0.95, 0.85, (night ? 0.38 : 0.45) * (1 - edge * 0.5)));
            ctx.SetLineWidth(2.2f);
            ctx.StrokePath(curve);
            ctx.SetStroke(Rgb(0.35, 0.2, 0.1, night ? 0.22 : 0.12));
            ctx.SetLineWidth(1.6f);
            ctx.Save(); ctx.Translate(4, 0); ctx.StrokePath(curve); ctx.Restore();
        }
        // Edge darkening + a crisp specular highlight on the left.
        ctx.SetBlend(SKBlendMode.Multiply);
        ctx.LinearGradient(new(cx - halfW, 0), new(cx + halfW, 0),
            new[] { Rgb(0.75, 0.65, 0.55), Rgb(1, 1, 1), Rgb(1, 1, 1), Rgb(0.7, 0.58, 0.48) });
        ctx.SetBlend(SKBlendMode.SrcOver);
        EllipseGlow(ctx, new(cx - halfW * 0.62f, domeTop + halfW + 30), 10, 120, Rgb(1, 1, 1), night ? 0.35 : 0.55);
        ctx.Restore();
        ctx.SetStroke(Rgb(1, 0.9, 0.75, night ? 0.45 : 0.6)); ctx.SetLineWidth(1.5f);
        ctx.StrokePath(dome);
        if (night)
        {
            // Bulb seen through the glass, and bloom over everything around it.
            EllipseGlow(ctx, Bulb, 42, 56, Rgb(1, 0.98, 0.88), 1, SKBlendMode.Screen);
            EllipseGlow(ctx, Bulb, 20, 30, Rgb(1, 1, 1), 1);
            EllipseGlow(ctx, Bulb, 260, 300, Rgb(1, 0.70, 0.38), 0.45, SKBlendMode.Screen);
        }
    }

    // MARK: - Wood helpers

    private static void WoodFill(Ctx ctx, SKPath path, bool dark, bool night, float lit)
    {
        ctx.Save();
        ctx.ClipPath(path);
        var b = night ? Rgb(0.46, 0.27, 0.13) : Rgb(0.55, 0.36, 0.20);
        ctx.SetFill(dark ? Raster.Blend(b, 0.35, SKColors.Black) : b);
        var box = path.Bounds;
        ctx.FillRect(box);
        var tex = WoodSwatch(dark);
        if (tex != null)
        {
            ctx.SetBlend(SKBlendMode.Multiply);
            ctx.DrawImage(tex, box.Inset(-40, -10));
            ctx.SetBlend(SKBlendMode.SrcOver);
        }
        ctx.SetFill(Rgb(1, 0.9, 0.75, lit)); ctx.FillRect(box);
        ctx.Restore();
    }

    private static readonly Dictionary<bool, SKImage?> Swatches = new();

    /// Near-white wood-grain multiply swatch from the photo texture.
    private static SKImage? WoodSwatch(bool dark)
    {
        lock (Swatches)
        {
            if (Swatches.TryGetValue(dark, out var s)) return s;
            using var tex = LoadTexture(dark ? "walnut-dark.jpg" : "walnut.jpg");
            SKImage? img = null;
            if (tex != null)
            {
                // Core Image's (0, 0, w, h·0.25) is y-up: the bottom quarter of the photo.
                int h = (int)(tex.Height * 0.25);
                img = Detail(tex, 0.6f, new SKRectI(0, tex.Height - h, tex.Width, tex.Height));
            }
            Swatches[dark] = img;
            return img;
        }
    }

    // MARK: - Record stand

    /// The part of the stand behind the sleeve (top surface up to the groove).
    private static void StandBackPart(Ctx ctx, bool night)
    {
        using var top = Quad(StandBack.l, StandBack.r, StandGroove.r, StandGroove.l);
        WoodFill(ctx, top, dark: false, night, lit: 0.18f);
        ctx.SetFill(Rgb(0.08, 0.04, 0.02, 0.85));
        using var groove = Quad(StandGroove.l, StandGroove.r, new(StandGroove.r.X, StandGroove.r.Y + 3), new(StandGroove.l.X, StandGroove.l.Y + 3));
        ctx.FillPath(groove);
    }

    /// Front of the stand: drawn over the sleeve's bottom edge.
    private static SKImage StandLip(SKRect frame, bool night) => Image(frame.Width, frame.Height, 2, ctx =>
    {
        ctx.Translate(-frame.Left, -frame.Top);
        var gl = new SKPoint(StandGroove.l.X, StandGroove.l.Y + 2);
        var gr = new SKPoint(StandGroove.r.X, StandGroove.r.Y + 2);
        using var top = Quad(gl, gr, StandFront.r, StandFront.l);
        WoodFill(ctx, top, dark: false, night, lit: 0.25f);
        var bl = new SKPoint(StandFront.l.X + 2, StandFront.l.Y + StandDepth);
        var br = new SKPoint(StandFront.r.X + 1, StandFront.r.Y + StandDepth);
        using var face = Quad(StandFront.l, StandFront.r, br, bl);
        WoodFill(ctx, face, dark: false, night, lit: 0.0f);
        ctx.Save(); ctx.ClipPath(face);
        ctx.LinearGradient(new(0, StandFront.r.Y), new(0, bl.Y), new[] { Rgb(0, 0, 0, 0.05), Rgb(0, 0, 0, 0.45) });
        ctx.Restore();
        ctx.SetStroke(Rgb(1, 0.85, 0.65, night ? 0.55 : 0.6)); ctx.SetLineWidth(1.4f);
        ctx.StrokeLine(StandFront.l, StandFront.r);
        // The sleeve's shadow in the groove.
        ctx.SetFill(Rgb(0, 0, 0, 0.35));
        using var groove = Quad(gl, gr, new(gr.X, gr.Y + 4), new(gl.X, gl.Y + 4));
        ctx.FillPath(groove);
    });

    // MARK: - Turntable

    private static SKImage DeskTurntable(SKRect frame, bool night)
    {
        var pal = Pal(night);
        return Image(frame.Width, frame.Height, 2, ctx =>
        {
            ctx.Translate(-frame.Left, -frame.Top);
            var fl = TtFront.l; var fr = TtFront.r;

            // Walnut base (front face).
            using var b = Quad(new(fl.X, fl.Y + TtLip), new(fr.X, fr.Y + TtLip), new(fr.X, TtBaseBottom), new(fl.X, TtBaseBottom));
            WoodFill(ctx, b, dark: true, night, lit: night ? 0.04f : 0.08f);
            ctx.Save(); ctx.ClipPath(b);
            ctx.LinearGradient(new(0, fl.Y + TtLip), new(0, TtBaseBottom), new[] { Rgb(0, 0, 0, 0.0), Rgb(0, 0, 0, 0.35) });
            ctx.LinearGradient(new(fl.X, 0), new(fr.X, 0), new[] { Rgb(1, 0.8, 0.6, 0.10), Rgb(0, 0, 0, 0.12) });
            ctx.Restore();
            ctx.Engrave("V I N Y L", new SKPoint(fl.X + 90, (fl.Y + TtBaseBottom) / 2 + 4), 11, 3, centered: true);

            // Cream top + its front lip.
            using var top = Quad(TtBack.l, TtBack.r, fr, fl);
            ctx.Save(); ctx.ClipPath(top);
            ctx.LinearGradient(new(0, TtBack.l.Y), new(0, fl.Y), new[] { Raster.Blend(pal.Cream, 0.12, pal.CreamShade), pal.Cream });
            ctx.LinearGradient(new(fl.X, 0), new(fr.X, 0),
                new[] { Rgb(1, 1, 1, night ? 0.06 : 0.1), Rgb(0, 0, 0, 0), Rgb(0.3, 0.15, 0.05, night ? 0.14 : 0.06) });
            ctx.Restore();
            using (var lip = Quad(fl, fr, new(fr.X, fr.Y + TtLip), new(fl.X, fl.Y + TtLip)))
            {
                ctx.SetFill(pal.CreamShade); ctx.FillPath(lip);
            }
            ctx.SetStroke(Rgb(1, 1, 1, 0.55)); ctx.SetLineWidth(1);
            ctx.StrokeLine(fl, fr);
            ctx.SetStroke(Rgb(0.4, 0.3, 0.2, 0.4));
            ctx.StrokeLine(TtBack.l, TtBack.r);

            // Platter shadow on the top plate.
            ctx.Save();
            ctx.ClipPath(top);
            ctx.SetShadow(8, 14, 16, Rgb(0, 0, 0, 0.45));
            ctx.SetFill(Rgb(0.2, 0.2, 0.2));
            ctx.FillEllipse(Ellipse(new(PlatterC.X, PlatterC.Y + PlatterH), PlatterRX, PlatterRY));
            ctx.Restore();

            // Platter side: a thick machined aluminium band with ridges.
            using var side = new SKPath();
            side.ArcTo(Ellipse(new(PlatterC.X, PlatterC.Y + PlatterH), PlatterRX, PlatterRY), 0, 180, true);
            side.ArcTo(Ellipse(PlatterC, PlatterRX, PlatterRY), 180, -180, false);
            side.Close();
            ctx.Save(); ctx.ClipPath(side);
            ctx.LinearGradient(new(PlatterC.X - PlatterRX, 0), new(PlatterC.X + PlatterRX, 0),
                new[] { Rgb(0.42, 0.38, 0.34), Rgb(0.92, 0.88, 0.82), Rgb(0.62, 0.58, 0.52), Rgb(0.82, 0.78, 0.72), Rgb(0.36, 0.32, 0.28) });
            for (int k = 0; k < 5; k++)
            {
                float dy = PlatterH * (k + 0.5f) / 5;
                ctx.SetStroke(Rgb(0, 0, 0, 0.22)); ctx.SetLineWidth(1.2f);
                ctx.StrokeEllipse(Ellipse(new(PlatterC.X, PlatterC.Y + dy), PlatterRX, PlatterRY));
                ctx.SetStroke(Rgb(1, 1, 1, 0.18)); ctx.SetLineWidth(0.8f);
                ctx.StrokeEllipse(Ellipse(new(PlatterC.X, PlatterC.Y + dy + 1.4f), PlatterRX, PlatterRY));
            }
            ctx.Restore();
            ctx.SetFill(Rgb(0.10, 0.10, 0.11));
            ctx.FillEllipse(Ellipse(PlatterC, PlatterRX, PlatterRY));

            // Controls, front right.
            ctx.SetFill(Rgb(0.08, 0.07, 0.07));
            ctx.FillEllipse(Ellipse(new(1148, 722), 5, 2.6f));
            var knob = new SKPoint(1192, 712);
            using var knobBody = Quad(new(knob.X - 13, knob.Y - 14), new(knob.X + 13, knob.Y - 14), new(knob.X + 13, knob.Y), new(knob.X - 13, knob.Y));
            ctx.Save();
            ctx.SetShadow(4, 4, 5, Rgb(0, 0, 0, 0.45));
            ctx.SetFill(Rgb(0.6, 0.45, 0.2)); ctx.FillPath(knobBody);
            ctx.FillEllipse(Ellipse(knob, 13, 5));
            ctx.Restore();
            ctx.Save();
            using (var clip = new SKPath())
            {
                clip.AddPath(knobBody);
                clip.AddOval(Ellipse(knob, 13, 5));
                ctx.ClipPath(clip);
            }
            ctx.LinearGradient(new(knob.X - 13, 0), new(knob.X + 13, 0), new[] { Rgb(0.42, 0.29, 0.12), Rgb(0.95, 0.80, 0.50), Rgb(0.55, 0.39, 0.17) });
            ctx.Restore();
            ctx.SetFill(Rgb(0.95, 0.84, 0.6));
            ctx.FillEllipse(Ellipse(new(knob.X, knob.Y - 14), 13, 5));
        });
    }

    /// Tonearm: black post, silver pivot and counterweight, straight arm, headshell on the record.
    private static SKImage DeskTonearm(SKRect frame) => Image(frame.Width, frame.Height, 2, ctx =>
    {
        ctx.Translate(-frame.Left, -frame.Top);
        var post = new SKPoint(1170, 600);
        var pivot = new SKPoint(1172, 548);
        var head = new SKPoint(978, 652);

        // Arm rest.
        ctx.SetFill(Rgb(0.15, 0.14, 0.13));
        ctx.FillRect(SKRect.Create(1210, 620, 5, 18));

        // Post: black cylinder with a satin top.
        var postBody = SKRect.Create(post.X - 21, post.Y - 36, 42, 36);
        ctx.Save();
        ctx.SetShadow(10, 10, 10, Rgb(0, 0, 0, 0.45));
        ctx.SetFill(Rgb(0.08, 0.08, 0.09));
        ctx.FillRect(postBody);
        ctx.FillEllipse(Ellipse(post, 21, 8));
        ctx.Restore();
        ctx.Save();
        using (var clip = new SKPath())
        {
            clip.AddRect(postBody);
            clip.AddOval(Ellipse(post, 21, 8));
            ctx.ClipPath(clip);
        }
        ctx.LinearGradient(new(post.X - 21, 0), new(post.X + 21, 0), new[] { Rgb(0.05, 0.05, 0.06), Rgb(0.32, 0.30, 0.30), Rgb(0.06, 0.06, 0.07) });
        ctx.Restore();
        ctx.SetFill(Rgb(0.25, 0.24, 0.24));
        ctx.FillEllipse(Ellipse(new(post.X, post.Y - 36), 21, 8));

        // Arm shadow on the plinth/record.
        ctx.Save();
        ctx.SetStroke(Rgb(0, 0, 0, 0.28)); ctx.SetLineWidth(6); ctx.SetLineCap(SKStrokeCap.Round);
        ctx.SetShadow(0, 0, 6, Rgb(0, 0, 0, 0.4));
        ctx.StrokeLine(new(pivot.X + 6, pivot.Y + 50), new(head.X + 12, head.Y + 16));
        ctx.Restore();

        // Counterweight behind the pivot (up and to the right).
        ctx.Save();
        ctx.Translate(pivot.X + 26, pivot.Y - 20); ctx.Rotate(-0.52f);
        using (var cw = RoundedRect(SKRect.Create(-20, -13, 40, 26), 5, 5)) ctx.ClipPath(cw);
        ctx.LinearGradient(new(0, -13), new(0, 13), new[] { Rgb(0.95, 0.95, 0.95), Rgb(0.55, 0.55, 0.57), Rgb(0.30, 0.30, 0.32) });
        ctx.Restore();

        // Arm tube.
        ctx.SetLineCap(SKStrokeCap.Round);
        ctx.SetStroke(Rgb(0.55, 0.55, 0.57)); ctx.SetLineWidth(6);
        var mid = new SKPoint(1070, 598);
        using (var tube = new SKPath())
        {
            tube.MoveTo(pivot); tube.QuadTo(mid, head);
            ctx.StrokePath(tube);
        }
        ctx.SetStroke(Rgb(0.97, 0.97, 0.97, 0.9)); ctx.SetLineWidth(2);
        using (var hl = new SKPath())
        {
            hl.MoveTo(pivot.X, pivot.Y - 2);
            hl.QuadTo(mid.X, mid.Y - 2, head.X, head.Y - 2);
            ctx.StrokePath(hl);
        }

        // Pivot housing.
        ctx.Save();
        ctx.ClipEllipse(Ellipse(pivot, 13, 13));
        ctx.LinearGradient(new(pivot.X - 13, pivot.Y - 13), new(pivot.X + 13, pivot.Y + 13), new[] { Rgb(1, 1, 1), Rgb(0.6, 0.6, 0.62), Rgb(0.3, 0.3, 0.32) });
        ctx.Restore();

        // Headshell + cartridge.
        ctx.Save();
        ctx.Translate(head.X, head.Y); ctx.Rotate(-0.42f);
        ctx.SetShadow(3, 6, 5, Rgb(0, 0, 0, 0.5));
        ctx.SetFill(Rgb(0.14, 0.13, 0.13));
        ctx.FillRect(SKRect.Create(-22, -6, 30, 13));
        ctx.Restore();
        ctx.Save();
        ctx.Translate(head.X, head.Y); ctx.Rotate(-0.42f);
        ctx.SetFill(Rgb(0.72, 0.36, 0.12));
        ctx.FillRect(SKRect.Create(-18, 4, 16, 7));
        ctx.SetStroke(Rgb(0.7, 0.7, 0.72)); ctx.SetLineWidth(1.5f);
        ctx.StrokeLine(new(-22, -4), new(-32, -10));
        ctx.Restore();
    });

    // MARK: - Lighting overlay (multiplied over everything, including the album art)

    private static SKImage LightingOverlay(bool night)
    {
        var img = Image(960, 540, 1, ctx =>
        {
            var r = SKRect.Create(0, 0, 960, 540);
            ctx.SetFill(SKColors.White); ctx.FillRect(r);
            if (night)
            {
                ctx.Save(); ctx.ClipRect(r);
                ctx.Translate(470, 330); ctx.Scale(1, 0.62f);
                ctx.RadialGradient(new SKPoint(0, 0), 700, new[] { Rgb(1, 1, 1), Rgb(1, 0.95, 0.9), Rgb(0.70, 0.58, 0.50) }, new[] { 0f, 0.55f, 1f });
                ctx.Restore();
            }
            else
            {
                // Soft window-frame shadows from the left.
                ctx.SetFill(Rgb(0.86, 0.83, 0.80));
                for (int i = 0; i < 3; i++)
                {
                    float x = 40 + i * 150;
                    using var band = Quad(new(x, 0), new(x + 24, 0), new(x + 260, 540), new(x + 236, 540));
                    ctx.FillPath(band);
                }
                ctx.Save(); ctx.ClipRect(r);
                ctx.LinearGradient(new(0, 0), new(960, 540), new[] { Rgb(1, 1, 1, 0), Rgb(0.9, 0.88, 0.86, 0.5) });
                ctx.Restore();
            }
        });
        if (night) return img;
        using (img) return Blur(img, 12);
    }

    // MARK: - Helpers

    /// Elliptical radial falloff from `color` at `alpha` to transparent.
    private static void EllipseGlow(Ctx ctx, SKPoint center, float rx, float ry, SKColor color, double alpha,
                                    SKBlendMode mode = SKBlendMode.SrcOver)
    {
        ctx.Save();
        ctx.SetBlend(mode);
        ctx.Translate(center.X, center.Y);
        ctx.Scale(1, ry / Math.Max(rx, 0.01f));
        ctx.RadialGradient(new SKPoint(0, 0), rx,
            new[] { color.WithAlpha(alpha), color.WithAlpha(alpha * 0.45), color.WithAlpha(0.0) },
            new[] { 0f, 0.45f, 1f }, extend: false);
        ctx.Restore();
    }

    /// Soft shadows under the turntable, stand, lamp and stack.
    private static SKImage ContactShadows(SceneConfig config)
    {
        using var img = Image(PlateW, PlateH, 0.5f, ctx =>
        {
            ctx.SetFill(Rgb(0.06, 0.02, 0.0, 0.75));
            ctx.FillRect(SKRect.Create(690, 788, 575, 26));                      // turntable
            using (var stand = Quad(new(234, 786), new(664, 764), new(668, 792), new(236, 812))) ctx.FillPath(stand);
            ctx.FillEllipse(SKRect.Create(LampX - 60, 600, 150, 22));             // lamp foot
            if (config.Stack is { Length: > 0 } stack)
            {
                var pts = stack[0].Corners.Select(c => new SKPoint((float)(c[0] * PlateW - 10), (float)(c[1] * PlateH + 12))).ToArray();
                using var p = new SKPath();
                p.AddPoly(pts, close: true);
                ctx.SetFill(Rgb(0.06, 0.02, 0.0, 0.6));
                ctx.FillPath(p);
            }
        });
        return Blur(img, 7);
    }
}
