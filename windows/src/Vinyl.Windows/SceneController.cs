using System;
using System.Collections.Generic;
using System.Linq;
using System.Threading.Tasks;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using SkiaSharp;
using Vinyl.Core;

namespace Vinyl.Windows;

internal static class SkiaWpf
{
    /// Frozen (thread-safe, shareable) WPF bitmap from a Skia image.
    public static unsafe BitmapSource ToBitmapSource(SKImage image)
    {
        var info = new SKImageInfo(image.Width, image.Height, SKColorType.Bgra8888, SKAlphaType.Premul);
        var pixels = new byte[info.BytesSize];
        fixed (byte* p = pixels)
        {
            if (!image.ReadPixels(info, (IntPtr)p, info.RowBytes, 0, 0))
                throw new InvalidOperationException("ReadPixels failed");
        }
        var bs = BitmapSource.Create(image.Width, image.Height, 96, 96, PixelFormats.Pbgra32, null, pixels, info.RowBytes);
        bs.Freeze();
        return bs;
    }

    public static Rect ToRect(SKRect r) => new(r.Left, r.Top, r.Width, r.Height);

    public static Layer ToLayer(LayerImage l) => new(ToBitmapSource(l.Image), ToRect(l.PlateRect));
}

/// A baked image placed on the plate (plate points, y down).
public sealed record Layer(BitmapSource Image, Rect PlateRect);

/// Everything a SceneView shows for one scene, baked and frozen.
public sealed class SceneContent
{
    public required SceneID Scene { get; init; }
    public required SceneConfig Config { get; init; }
    public required PlateSpace Space { get; init; }
    public required bool HideBackground { get; init; }
    public Layer? Background { get; init; }
    public Layer? Turntable { get; init; }
    public required Layer[] Foregrounds { get; init; }
    public Layer? LightingOverlay { get; init; }
    public Layer? RecordShade { get; init; }
    public required RecordGeometry Record { get; init; }
    public required BitmapSource Disc { get; init; }
    public required BitmapSource Sheen { get; init; }
    public required BitmapSource Spindle { get; init; }
    public required float SpindlePad { get; init; }
    public Layer? Sleeve { get; set; }
    public required BitmapSource Label { get; set; }
    public required Layer?[] Stack { get; set; }
    public required double Vignette { get; init; }
    public required double Grain { get; init; }
    public bool PausesInLowPower => Config.PausesInLowPower ?? false;
    /// Kept to bake new sleeves/labels when the artwork changes.
    public required SceneBaker Baker { get; init; }
}

/// Owns baking for a set of SceneViews showing the same scene (all desktop windows, or the
/// calibration preview). Bakes off the UI thread; stale results are dropped.
public sealed class SceneController
{
    private readonly List<SceneView> views = new();
    private SceneContent? content;
    private int generation;
    private int artGeneration;
    private int historyGeneration;
    private static readonly Lazy<BitmapSource> SharedDisc = new(() => SkiaWpf.ToBitmapSource(PlaceholderPlates.SharedRecordTexture));

    public SceneID Scene { get; private set; } = SceneID.Turntable;
    public SceneConfig? ConfigOverride { get; private set; }
    public bool HideBackground { get; private set; }
    /// Pixels per plate point for baked layers.
    public float BakeScale { get; set; } = 2;

    private Artwork? artwork;
    private IReadOnlyList<Artwork> history = Array.Empty<Artwork>();

    public SceneContent? Content => content;

    public void Attach(SceneView v)
    {
        views.Add(v);
        if (content != null) v.SetContent(content);
    }

    public void Detach(SceneView v) { views.Remove(v); v.Teardown(); }

    public void DetachAll()
    {
        foreach (var v in views) v.Teardown();
        views.Clear();
    }

    /// Rebuilds everything (scene switch, new plates, calibration edits).
    public void Load(SceneID scene, bool hideBackground, SceneConfig? configOverride = null)
    {
        Scene = scene; HideBackground = hideBackground; ConfigOverride = configOverride;
        int gen = ++generation;
        artGeneration++; historyGeneration++;
        var art = artwork; var hist = history.ToArray(); var scale = BakeScale;
        Task.Run(() => Build(scene, configOverride, hideBackground, scale, art, hist)).ContinueWith(t =>
        {
            if (t.Exception != null) { Log.Info($"scene bake failed: {t.Exception.GetBaseException()}"); return; }
            if (gen != generation) return;
            content = t.Result;
            foreach (var v in views) v.SetContent(content);
        }, TaskScheduler.FromCurrentSynchronizationContext());
    }

    private static SceneContent Build(SceneID scene, SceneConfig? configOverride, bool hide, float scale,
                                      Artwork? artwork, Artwork[] history)
    {
        var config = configOverride ?? SceneConfig.Load(scene);
        var plates = PlaceholderPlates.Plates(scene, config);
        var b = new SceneBaker(scene, config, plates, hide, scale);
        var disc = ReferenceEquals(plates.RecordTexture, PlaceholderPlates.SharedRecordTexture)
            ? SharedDisc.Value : SkiaWpf.ToBitmapSource(plates.RecordTexture);
        var art = artwork?.Image;
        return new SceneContent
        {
            Scene = scene,
            Config = config,
            Space = b.Space,
            HideBackground = hide,
            Background = b.Background == null ? null : SkiaWpf.ToLayer(b.Background),
            Turntable = b.Turntable == null ? null : SkiaWpf.ToLayer(b.Turntable),
            Foregrounds = b.Foregrounds.Select(SkiaWpf.ToLayer).ToArray(),
            LightingOverlay = b.LightingOverlay == null ? null : SkiaWpf.ToLayer(b.LightingOverlay),
            RecordShade = b.RecordShade == null ? null : SkiaWpf.ToLayer(b.RecordShade),
            Record = b.Record,
            Disc = disc,
            Sheen = SkiaWpf.ToBitmapSource(b.Sheen),
            Spindle = SkiaWpf.ToBitmapSource(b.Spindle.Image),
            SpindlePad = b.Spindle.Pad,
            Sleeve = BakeSleeve(b, art),
            Label = BakeLabel(b, art),
            Stack = BakeStack(b, history),
            Vignette = b.Vignette,
            Grain = b.Grain,
            Baker = b,
        };
    }

    private static Layer? BakeSleeve(SceneBaker b, SKImage? art)
    {
        var l = b.MainSleeve(art ?? b.Plates.PlaceholderSleeve);
        if (l == null) return null;
        using (l.Image) return SkiaWpf.ToLayer(l);
    }

    private static BitmapSource BakeLabel(SceneBaker b, SKImage? art)
    {
        using var l = b.Label(art ?? b.Plates.PlaceholderLabel);
        return SkiaWpf.ToBitmapSource(l);
    }

    private static Layer?[] BakeStack(SceneBaker b, Artwork[] history)
    {
        var quads = b.Config.Stack ?? Array.Empty<QuadConfig>();
        var result = new Layer?[quads.Length];
        for (int i = 0; i < quads.Length; i++)
        {
            var img = (i < history.Length ? history[i].Image : null) ?? PlaceholderPlates.StackPlaceholder(i);
            var l = b.StackSleeve(i, img);
            using (l.Image) result[i] = SkiaWpf.ToLayer(l);
        }
        return result;
    }

    /// Current album art, or null for the placeholder sleeve/label.
    public void SetArtwork(Artwork? art, bool animated = true)
    {
        artwork = art;
        var c = content;
        if (c == null) return;
        int gen = ++artGeneration;
        int sceneGen = generation;
        Task.Run(() => (BakeSleeve(c.Baker, art?.Image), BakeLabel(c.Baker, art?.Image))).ContinueWith(t =>
        {
            if (t.Exception != null) { Log.Info($"artwork bake failed: {t.Exception.GetBaseException().Message}"); return; }
            if (gen != artGeneration || sceneGen != generation) return;
            c.Sleeve = t.Result.Item1;
            c.Label = t.Result.Item2;
            foreach (var v in views) v.SetArtwork(c.Sleeve, c.Label, animated);
        }, TaskScheduler.FromCurrentSynchronizationContext());
    }

    /// Previously played covers, most recent first. `pushed`: a new cover went on top,
    /// so drop it onto the pile instead of crossfading.
    public void SetHistory(IReadOnlyList<Artwork> images, bool animated = true, bool pushed = false)
    {
        history = images;
        var c = content;
        if (c == null || (c.Config.Stack?.Length ?? 0) == 0) return;
        int gen = ++historyGeneration;
        int sceneGen = generation;
        var hist = images.ToArray();
        Task.Run(() => BakeStack(c.Baker, hist)).ContinueWith(t =>
        {
            if (t.Exception != null) { Log.Info($"stack bake failed: {t.Exception.GetBaseException().Message}"); return; }
            if (gen != historyGeneration || sceneGen != generation) return;
            c.Stack = t.Result;
            foreach (var v in views) v.SetStack(c.Stack, animated, pushed);
        }, TaskScheduler.FromCurrentSynchronizationContext());
    }

    public void SetSpinning(bool on) { foreach (var v in views) v.SetSpinning(on); }
    public void SetLowPowerPause(bool on) { foreach (var v in views) v.SetLowPowerPause(on); }
}
