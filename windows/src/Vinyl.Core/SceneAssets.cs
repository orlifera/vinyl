using SkiaSharp;

namespace Vinyl.Core;

/// Where a scene's files come from. The user's folder wins over the app's bundled Assets, file by
/// file, so photo plates and calibrated geometry can be dropped in without rebuilding:
///   %APPDATA%\Vinyl\Scenes\&lt;scene&gt;\
///     background.png        full room (required to switch from placeholder art)
///     foreground.png        transparent; things on top of the record/sleeve (tonearm, stand lip)
///     lighting_overlay.png  transparent; multiplied over everything (shadows, light colour)
///     turntable_only.png    transparent cut-out of the turntable for Hide background
///     scene.json            live-layer geometry (written by Edit scene geometry…)
public static class SceneAssets
{
    /// Photo plates or scene.json changed (calibration window).
    public static event Action? Changed;
    public static void NotifyChanged() => Changed?.Invoke();

    /// Bundled assets: &lt;app dir&gt;\Assets\{Scenes,Textures}. Overridable for tests (VINYL_ASSETS).
    public static string BundleRoot { get; set; } =
        Environment.GetEnvironmentVariable("VINYL_ASSETS") ?? System.IO.Path.Combine(AppContext.BaseDirectory, "Assets");

    public static string UserRoot { get; set; } = System.IO.Path.Combine(
        Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Vinyl", "Scenes");

    /// Widest screen in pixels; plate images are downsampled to what it can show.
    public static double MaxScreenPixelWidth { get; set; } = 2560;

    public static string UserDir(SceneID id) => System.IO.Path.Combine(UserRoot, id.RawValue());

    /// Creates the user's scene folders (empty) so there's somewhere obvious to drop files.
    public static void EnsureUserDirs()
    {
        foreach (var id in SceneIDs.All)
        {
            try { Directory.CreateDirectory(UserDir(id)); } catch { }
        }
    }

    public static string? Path(SceneID id, string file)
    {
        var user = System.IO.Path.Combine(UserDir(id), file);
        if (File.Exists(user)) return user;
        var bundled = System.IO.Path.Combine(BundleRoot, "Scenes", id.RawValue(), file);
        return File.Exists(bundled) ? bundled : null;
    }

    public static string? Texture(string file)
    {
        var p = System.IO.Path.Combine(BundleRoot, "Textures", file);
        return File.Exists(p) ? p : null;
    }

    /// Loads a plate image, downsampled to what the largest screen can show
    /// (5K plates on a smaller display would just waste memory).
    public static SKImage? Image(SceneID id, string file)
    {
        var path = Path(id, file);
        if (path == null) return null;
        try
        {
            using var bmp = SKBitmap.Decode(path);
            if (bmp == null) { Log.Info($"couldn't read {path}"); return null; }
            double max = Math.Max(2560, MaxScreenPixelWidth * 1.1);
            int longest = Math.Max(bmp.Width, bmp.Height);
            if (longest <= max) return SKImage.FromBitmap(bmp.Copy());
            double s = max / longest;
            var info = new SKImageInfo((int)Math.Round(bmp.Width * s), (int)Math.Round(bmp.Height * s), SKColorType.Rgba8888, SKAlphaType.Premul);
            using var resized = bmp.Resize(info, new SKSamplingOptions(SKCubicResampler.Mitchell));
            return resized == null ? null : SKImage.FromBitmap(resized.Copy());
        }
        catch (Exception e)
        {
            Log.Info($"couldn't read {path}: {e.Message}");
            return null;
        }
    }

    /// Writes calibrated geometry to the user's folder.
    public static void Save(SceneConfig config, SceneID id)
    {
        EnsureUserDirs();
        var target = System.IO.Path.Combine(UserDir(id), "scene.json");
        var tmp = target + ".tmp";
        File.WriteAllText(tmp, config.Rounded().ToJson());
        File.Move(tmp, target, overwrite: true);
    }

    /// Removes the user's scene.json so the bundled geometry applies again.
    public static void ResetGeometry(SceneID id)
    {
        try { File.Delete(System.IO.Path.Combine(UserDir(id), "scene.json")); } catch { }
    }

    public static bool HasUserGeometry(SceneID id) => File.Exists(System.IO.Path.Combine(UserDir(id), "scene.json"));
}
