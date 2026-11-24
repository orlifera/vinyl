using SkiaSharp;

namespace Vinyl.Core;

/// Debug output shared by VINYL_DUMP_PLATES and Vinyl.Tools.
public static class PlateDump
{
    /// Every scene composited at `width`×`height` (placeholder art, record at rest), plus the
    /// Hide-background variant, as &lt;scene&gt;-frame.png / &lt;scene&gt;-frame-hidden.png.
    public static void Frames(string dir, int width = 1920, int height = 1080, SKImage? artwork = null)
    {
        Directory.CreateDirectory(dir);
        foreach (var id in SceneIDs.All)
        {
            PlaceholderPlates.Invalidate();
            var config = SceneConfig.Load(id);
            var plates = PlaceholderPlates.Plates(id, config);
            float scale = (float)Math.Clamp(Math.Max(width / 1920.0, height / 1080.0), 0.75, 2.0);
            foreach (var hide in new[] { false, true })
            {
                var baker = new SceneBaker(id, config, plates, hide, scale);
                using var frame = FrameRenderer.Render(baker, artwork, Array.Empty<SKImage>(), width, height);
                Write(frame, Path.Combine(dir, $"{id.RawValue()}-frame{(hide ? "-hidden" : "")}.png"));
            }
        }
        PlaceholderPlates.Invalidate();
    }

    public static void Write(SKImage img, string path)
    {
        using var data = img.Encode(SKEncodedImageFormat.Png, 100);
        using var f = File.Create(path);
        data.SaveTo(f);
    }
}
