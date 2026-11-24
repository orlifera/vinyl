using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Animation;
using System.Windows.Media.Imaging;
using System.Windows.Shapes;
using Vinyl.Core;

namespace Vinyl.Windows;

/// Hosts one scene. All scene layers live in `plate`, a canvas in plate coordinates (1920 wide);
/// aspect-fill + focal point is applied once to it.
///
/// Layer order (bottom to top): background, sleeve, plinth, record (+ static sheen), record shade,
/// stack (After Hours), foregrounds, lighting; then screen-space vignette and grain.
/// With hidden background only the sleeve, turntable and stack are drawn, over the wallpaper.
public sealed class SceneView : Grid
{
    private readonly Canvas plate = new() { ClipToBounds = true, HorizontalAlignment = HorizontalAlignment.Left, VerticalAlignment = VerticalAlignment.Top };
    private readonly Rectangle vignette = new() { IsHitTestVisible = false };
    private readonly Rectangle grain = new() { IsHitTestVisible = false };
    private SceneContent? content;

    private CrossfadeImage? sleeve;
    private CrossfadeImage? label;
    private readonly List<(Canvas holder, CrossfadeImage image)> stack = new();   // index 0 = top of the pile
    private RotateTransform? spinRotate;
    private SpinMotion? spin;
    private WpfSpinOutput? spinOutput;

    private bool wantsSpin;
    private bool lowPowerPause;
    private bool suspended;
    private Brush backdrop = Brushes.Black;
    private readonly Rectangle wallpaper = new() { IsHitTestVisible = false, Visibility = Visibility.Collapsed };

    public SceneView()
    {
        Background = Brushes.Black;
        ClipToBounds = true;
        RenderOptions.SetBitmapScalingMode(plate, BitmapScalingMode.HighQuality);
        Children.Add(wallpaper);
        Children.Add(plate);
        Children.Add(vignette);
        RenderOptions.SetBitmapScalingMode(grain, BitmapScalingMode.NearestNeighbor);
        Children.Add(grain);
        SizeChanged += (_, _) => LayoutPlate();
    }

    public SceneContent? Content => content;

    /// What shows through when the background is hidden: the desktop colour and wallpaper.
    public void SetBackdrop(Color color, Brush? image)
    {
        var b = new SolidColorBrush(color);
        b.Freeze();
        backdrop = b;
        wallpaper.Fill = image;
        ApplyBackdrop();
    }

    private void ApplyBackdrop()
    {
        bool hide = content?.HideBackground == true;
        Background = hide ? backdrop : Brushes.Black;
        wallpaper.Visibility = hide && wallpaper.Fill != null ? Visibility.Visible : Visibility.Collapsed;
    }

    public void SetContent(SceneContent c)
    {
        spin?.Invalidate();
        plate.Children.Clear();
        stack.Clear();
        content = c;

        ApplyBackdrop();
        plate.Width = c.Space.Width;
        plate.Height = c.Space.Height;

        Add(c.Background);
        sleeve = new CrossfadeImage();
        plate.Children.Add(sleeve);
        if (c.Sleeve != null) sleeve.Set(c.Sleeve, animated: false);
        Add(c.Turntable);
        AddRecord(c);
        Add(c.RecordShade);

        // Bottom-most first so index 0 ends up on top.
        var layers = c.Stack;
        var holders = new List<(Canvas, CrossfadeImage)>();
        for (int i = layers.Length - 1; i >= 0; i--)
        {
            var holder = new Canvas();
            var img = new CrossfadeImage();
            holder.Children.Add(img);
            if (layers[i] is { } l) img.Set(l, animated: false);
            plate.Children.Add(holder);
            holders.Insert(0, (holder, img));
        }
        stack.AddRange(holders);

        foreach (var f in c.Foregrounds) Add(f);
        Add(c.LightingOverlay);

        double v = c.Vignette;
        vignette.Visibility = v > 0 ? Visibility.Visible : Visibility.Collapsed;
        vignette.Fill = new RadialGradientBrush
        {
            Center = new Point(0.5, 0.5),
            GradientOrigin = new Point(0.5, 0.5),
            RadiusX = 0.7,
            RadiusY = 0.7,
            GradientStops =
            {
                new GradientStop(Color.FromArgb(0, 0, 0, 0), 0),
                new GradientStop(Color.FromArgb(0, 0, 0, 0), 0.45),
                new GradientStop(Color.FromArgb((byte)Math.Round(v * 0.6 * 255), 0, 0, 0), 0.75),
                new GradientStop(Color.FromArgb((byte)Math.Round(v * 255), 0, 0, 0), 1),
            },
        };
        grain.Opacity = c.Grain;
        grain.Visibility = c.Grain > 0 ? Visibility.Visible : Visibility.Collapsed;
        UpdateGrain();
        LayoutPlate();

        spinOutput = new WpfSpinOutput(spinRotate!);
        spin = new SpinMotion(spinOutput);
        spinOutput.Motion = spin;
        spin.SetSpinning(ShouldSpin, animated: false);
        spin.SetSuspended(suspended);
    }

    private void Add(Layer? l)
    {
        if (l == null) return;
        plate.Children.Add(MakeImage(l));
    }

    internal static Image MakeImage(Layer l)
    {
        var img = new Image { Source = l.Image, Width = l.PlateRect.Width, Height = l.PlateRect.Height, Stretch = Stretch.Fill };
        Canvas.SetLeft(img, l.PlateRect.X);
        Canvas.SetTop(img, l.PlateRect.Y);
        return img;
    }

    /// root (tilt rotation) → squash (the orthographic tilt) → spinner (disc + label, rotates);
    /// the sheen sits in the squash but doesn't spin; the spindle stays upright in the root.
    private void AddRecord(SceneContent c)
    {
        var r = c.Record;
        double cx = r.Center.X, cy = r.Center.Y;
        var root = new Canvas { RenderTransform = new RotateTransform(r.TiltDeg, cx, cy) };
        var squash = new Canvas { RenderTransform = new ScaleTransform(1, r.Squash, cx, cy) };
        spinRotate = new RotateTransform(0, cx, cy);
        var spinner = new Canvas { RenderTransform = spinRotate };
        RenderOptions.SetBitmapScalingMode(spinner, BitmapScalingMode.Linear);

        var disc = new Image { Source = c.Disc, Width = 2 * r.R, Height = 2 * r.R, Stretch = Stretch.Fill };
        Canvas.SetLeft(disc, cx - r.R);
        Canvas.SetTop(disc, cy - r.R);
        spinner.Children.Add(disc);
        label = new CrossfadeImage();
        label.Set(new Layer(c.Label, new Rect(cx - r.LabelR, cy - r.LabelR, 2 * r.LabelR, 2 * r.LabelR)), animated: false);
        spinner.Children.Add(label);
        squash.Children.Add(spinner);

        var sheen = new Image { Source = c.Sheen, Width = 2 * r.R, Height = 2 * r.R, Stretch = Stretch.Fill };
        Canvas.SetLeft(sheen, cx - r.R);
        Canvas.SetTop(sheen, cy - r.R);
        squash.Children.Add(sheen);
        root.Children.Add(squash);

        var s = r.SpindleRect;
        double pad = c.SpindlePad;
        var spindle = new Image { Source = c.Spindle, Width = s.Width + 2 * pad, Height = s.Height + 2 * pad, Stretch = Stretch.Fill };
        Canvas.SetLeft(spindle, s.Left - pad);
        Canvas.SetTop(spindle, s.Top - pad);
        root.Children.Add(spindle);
        plate.Children.Add(root);
    }

    /// Nothing on screen to see (asleep, locked, covered): freeze the record.
    public void SetSuspended(bool on)
    {
        suspended = on;
        spin?.SetSuspended(on);
    }

    public void SetArtwork(Layer? sleeveLayer, BitmapSource labelImage, bool animated)
    {
        if (sleeveLayer != null) sleeve?.Set(sleeveLayer, animated);
        if (content != null && label != null)
        {
            var r = content.Record;
            label.Set(new Layer(labelImage, new Rect(r.Center.X - r.LabelR, r.Center.Y - r.LabelR, 2 * r.LabelR, 2 * r.LabelR)), animated);
        }
    }

    public void SetStack(Layer?[] layers, bool animated, bool pushed)
    {
        for (int i = 0; i < stack.Count && i < layers.Length; i++)
            if (layers[i] is { } l) stack[i].image.Set(l, animated && !(pushed && i == 0));
        if (animated && pushed && !suspended && stack.Count > 0) DropOnto(stack[0].holder);
    }

    /// The previous cover lands on the stack: falls in from above, settles.
    private static void DropOnto(Canvas holder)
    {
        var duration = TimeSpan.FromSeconds(0.55);
        var ease = new CubicBezierEase(0.2, 0.7, 0.3, 1);
        var move = new TranslateTransform();
        holder.RenderTransform = move;
        move.BeginAnimation(TranslateTransform.XProperty, new DoubleAnimation(-30, 0, duration) { EasingFunction = ease });
        move.BeginAnimation(TranslateTransform.YProperty, new DoubleAnimation(-110, 0, duration) { EasingFunction = ease });
        holder.BeginAnimation(OpacityProperty, new DoubleAnimation(0, 1, TimeSpan.FromSeconds(0.275)));
    }

    public void SetSpinning(bool on)
    {
        wantsSpin = on;
        spin?.SetSpinning(ShouldSpin);
    }

    /// Energy Saver is on and the user wants it to pause spinning.
    public void SetLowPowerPause(bool on)
    {
        lowPowerPause = on;
        spin?.SetSpinning(ShouldSpin);
    }

    private bool ShouldSpin => wantsSpin && !(lowPowerPause && (content?.PausesInLowPower ?? false));

    public void Teardown()
    {
        spin?.Invalidate();
        spin = null;
    }

    protected override void OnDpiChanged(DpiScale oldDpi, DpiScale newDpi)
    {
        base.OnDpiChanged(oldDpi, newDpi);
        UpdateGrain();
    }

    /// Grain is in screen space so it stays pixel-sized everywhere.
    private void UpdateGrain()
    {
        if (content == null || content.Grain <= 0) return;
        double scale = VisualTreeHelper.GetDpi(this).DpiScaleX;
        double side = SceneBaker.GrainTilePixels / scale;
        grain.Fill = new ImageBrush(GrainBitmap.Value)
        {
            TileMode = TileMode.Tile,
            Stretch = Stretch.Fill,
            ViewportUnits = BrushMappingMode.Absolute,
            Viewport = new Rect(0, 0, side, side),
        };
    }

    private static readonly Lazy<BitmapSource> GrainBitmap = new(() => SkiaWpf.ToBitmapSource(SceneBaker.GrainTile.Value));

    /// Aspect-fill the plate into the view, keeping the focal point as centered as possible
    /// without exposing the plate's edges.
    private void LayoutPlate()
    {
        if (content == null || ActualWidth <= 0 || ActualHeight <= 0) return;
        var (s, ox, oy) = SceneBaker.Fit(content.Space, content.Config.FocalPoint, ActualWidth, ActualHeight);
        plate.RenderTransform = new MatrixTransform(s, 0, 0, s, ox, oy);
    }
}

/// An image that fades to its next source (track change).
internal sealed class CrossfadeImage : Canvas
{
    private Image? front;

    public void Set(Layer layer, bool animated, double duration = 0.4)
    {
        var next = SceneView.MakeImage(layer);
        var old = front;
        Children.Add(next);
        front = next;
        if (old == null) return;
        if (!animated) { Children.Remove(old); return; }
        var fade = new DoubleAnimation(0, 1, TimeSpan.FromSeconds(duration))
        {
            EasingFunction = new CubicBezierEase(0.42, 0, 0.58, 1),   // easeInEaseOut
        };
        fade.Completed += (_, _) => Children.Remove(old);
        next.BeginAnimation(OpacityProperty, fade);
    }
}

/// CSS-style cubic-bezier easing (CAMediaTimingFunction(controlPoints:)).
internal sealed class CubicBezierEase : EasingFunctionBase
{
    private readonly double x1, y1, x2, y2;

    public CubicBezierEase(double x1, double y1, double x2, double y2)
    {
        this.x1 = x1; this.y1 = y1; this.x2 = x2; this.y2 = y2;
        EasingMode = EasingMode.EaseIn;   // EaseInCore is used as-is
    }

    protected override double EaseInCore(double t)
    {
        // Solve x(u) = t for u (Newton, then bisection), return y(u).
        double u = t;
        for (int i = 0; i < 8; i++)
        {
            double x = Bez(u, x1, x2) - t;
            double dx = BezD(u, x1, x2);
            if (Math.Abs(x) < 1e-6) break;
            if (Math.Abs(dx) < 1e-6) break;
            u -= x / dx;
        }
        if (u < 0 || u > 1 || Math.Abs(Bez(u, x1, x2) - t) > 1e-4)
        {
            double lo = 0, hi = 1;
            u = t;
            for (int i = 0; i < 30; i++)
            {
                double x = Bez(u, x1, x2);
                if (Math.Abs(x - t) < 1e-6) break;
                if (x < t) lo = u; else hi = u;
                u = (lo + hi) / 2;
            }
        }
        return Bez(u, y1, y2);
    }

    private static double Bez(double u, double p1, double p2) =>
        3 * (1 - u) * (1 - u) * u * p1 + 3 * (1 - u) * u * u * p2 + u * u * u;

    private static double BezD(double u, double p1, double p2) =>
        3 * (1 - u) * (1 - u) * p1 + 6 * (1 - u) * u * (p2 - p1) + 3 * u * u * (1 - p2);

    protected override Freezable CreateInstanceCore() => new CubicBezierEase(x1, y1, x2, y2);
}

/// SpinMotion's output on a WPF RotateTransform. Steady spin is a WPF animation; ramps tick on
/// CompositionTarget.Rendering (the display refresh), like the Mac app's display link.
internal sealed class WpfSpinOutput : ISpinOutput
{
    private readonly RotateTransform rotate;
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private bool ticking;
    public SpinMotion? Motion { get; set; }

    public WpfSpinOutput(RotateTransform rotate) { this.rotate = rotate; }

    public double Now => clock.Elapsed.TotalSeconds;

    /// CA angles are counter-clockwise radians; WPF's are clockwise degrees.
    private static double Degrees(double angle) => -angle * 180 / Math.PI;

    public void SetAngle(double angle)
    {
        rotate.BeginAnimation(RotateTransform.AngleProperty, null);
        rotate.Angle = Degrees(angle);
    }

    public void StartSteady(double angle, double omega)
    {
        double from = Degrees(angle);
        var anim = new DoubleAnimation(from, from + 360, TimeSpan.FromSeconds(2 * Math.PI / omega))
        {
            RepeatBehavior = RepeatBehavior.Forever,
        };
        Timeline.SetDesiredFrameRate(anim, 60);
        rotate.BeginAnimation(RotateTransform.AngleProperty, anim);
    }

    public void StopSteady() => rotate.BeginAnimation(RotateTransform.AngleProperty, null);

    public void StartTicks()
    {
        if (ticking) return;
        ticking = true;
        CompositionTarget.Rendering += OnRendering;
    }

    public void StopTicks()
    {
        if (!ticking) return;
        ticking = false;
        CompositionTarget.Rendering -= OnRendering;
    }

    private void OnRendering(object? sender, EventArgs e) => Motion?.Tick();
}
