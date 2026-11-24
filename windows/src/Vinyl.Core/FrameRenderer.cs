using SkiaSharp;

namespace Vinyl.Core;

/// Composites a baked scene into one image, in the same layer order and geometry the Windows
/// desktop view uses. Used for VINYL_DUMP_PLATES frames and the tests (it runs on macOS too).
public static class FrameRenderer
{
    /// `angle`: record rotation in radians, clockwise on screen.
    public static SKImage Render(SceneBaker b, SKImage? artwork, IReadOnlyList<SKImage> history, int width, int height,
                                 double angle = 0, float pixelScale = 1)
    {
        using var surface = SKSurface.Create(new SKImageInfo(width, height, SKColorType.Rgba8888, SKAlphaType.Premul))!;
        var c = surface.Canvas;
        c.Clear(b.HideBackground ? SKColors.Transparent : SKColors.Black);
        var (s, ox, oy) = SceneBaker.Fit(b.Space, b.Config.FocalPoint, width, height);
        using var paint = new SKPaint { IsAntialias = true };

        c.Save();
        c.ClipRect(SKRect.Create(0, 0, width, height));
        c.Translate((float)ox, (float)oy);
        c.Scale((float)s);
        c.ClipRect(SKRect.Create(0, 0, b.Space.Width, b.Space.Height));

        void Draw(LayerImage? l)
        {
            if (l != null) c.DrawImage(l.Image, l.PlateRect, Raster.HighQuality, paint);
        }

        Draw(b.Background);
        var art = artwork ?? b.Plates.PlaceholderSleeve;
        var sleeve = b.MainSleeve(art);
        Draw(sleeve);
        sleeve?.Image.Dispose();
        Draw(b.Turntable);
        DrawRecord(c, b, artwork, angle, paint);
        Draw(b.RecordShade);
        if (b.Config.Stack is { } stack)
            for (int i = stack.Length - 1; i >= 0; i--)
                Draw(b.StackSleeve(i, i < history.Count ? history[i] : PlaceholderPlates.StackPlaceholder(i)));
        foreach (var f in b.Foregrounds) Draw(f);
        Draw(b.LightingOverlay);
        c.Restore();

        // Screen-space vignette and grain.
        if (b.Vignette > 0)
        {
            float v = (float)b.Vignette;
            using var shader = SKShader.CreateRadialGradient(new SKPoint(width / 2f, height / 2f), 0.7f * width,
                new[] { SKColors.Transparent, SKColors.Transparent, Raster.White(0, v * 0.6), Raster.White(0, v) },
                new[] { 0f, 0.45f, 0.75f, 1f }, SKShaderTileMode.Clamp,
                SKMatrix.CreateScale(1, height / (float)width, width / 2f, height / 2f));
            using var p = new SKPaint { Shader = shader };
            c.DrawRect(SKRect.Create(0, 0, width, height), p);
        }
        if (b.Grain > 0)
        {
            var tile = SceneBaker.GrainTile.Value;
            using var shader = tile.ToShader(SKShaderTileMode.Repeat, SKShaderTileMode.Repeat,
                SKMatrix.CreateScale(1, 1));
            using var p = new SKPaint { Shader = shader, Color = SKColors.White.WithAlpha((byte)Math.Round(b.Grain * 255)) };
            c.DrawRect(SKRect.Create(0, 0, width, height), p);
        }
        c.Flush();
        return surface.Snapshot();
    }

    private static void DrawRecord(SKCanvas c, SceneBaker b, SKImage? artwork, double angle, SKPaint paint)
    {
        var r = b.Record;
        c.Save();
        c.Translate(r.Center.X, r.Center.Y);
        c.RotateDegrees(r.TiltDeg);
        c.Scale(1, r.Squash);
        c.Save();
        c.RotateRadians((float)angle);
        c.DrawImage(b.Plates.RecordTexture, SKRect.Create(-r.R, -r.R, 2 * r.R, 2 * r.R), Raster.HighQuality, paint);
        using (var label = b.Label(artwork ?? b.Plates.PlaceholderLabel))
            c.DrawImage(label, SKRect.Create(-r.LabelR, -r.LabelR, 2 * r.LabelR, 2 * r.LabelR), Raster.HighQuality, paint);
        c.Restore();
        c.DrawImage(b.Sheen, SKRect.Create(-r.R, -r.R, 2 * r.R, 2 * r.R), Raster.HighQuality, paint);
        c.Restore();
        var sp = b.Spindle;
        var dst = r.SpindleRect;
        c.Save();
        c.Translate(r.Center.X, r.Center.Y);
        c.RotateDegrees(r.TiltDeg);
        c.Translate(-r.Center.X, -r.Center.Y);
        c.DrawImage(sp.Image, new SKRect(dst.Left - sp.Pad, dst.Top - sp.Pad, dst.Right + sp.Pad, dst.Bottom + sp.Pad), Raster.HighQuality, paint);
        c.Restore();
    }
}
