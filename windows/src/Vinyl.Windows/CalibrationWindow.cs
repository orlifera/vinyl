using System;
using System.Diagnostics;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using Vinyl.Core;
using Forms = System.Windows.Forms;

namespace Vinyl.Windows;

/// "Edit scene geometry…": the scene rendered live with draggable handles for the sleeve corners,
/// record ellipse, stack quads and focal point. Saves scene.json to %APPDATA%\Vinyl\Scenes\&lt;scene&gt;\.
internal sealed class CalibrationWindow : Window
{
    public const double BarHeight = 52;
    private static CalibrationWindow? shared;

    public static void ShowFor(SceneID scene, NowPlayingService nowPlaying)
    {
        if (shared != null)
        {
            if (shared.WindowState == WindowState.Minimized) shared.WindowState = WindowState.Normal;
            shared.Activate();
            return;
        }
        SceneAssets.EnsureUserDirs();
        shared = new CalibrationWindow(scene, nowPlaying);
        shared.Closed += (_, _) => shared = null;
        shared.Show();
        shared.Activate();
    }

    // Model
    private SceneID scene;
    private SceneConfig config;
    private bool dirty;
    private string message = "";

    private readonly NowPlayingService nowPlaying;
    private readonly SceneController preview = new() { BakeScale = 0.75f };
    private readonly SceneView previewView = new();
    private readonly Grid stage = new() { HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center };
    private readonly Canvas overlay = new() { Background = Brushes.Transparent };
    private readonly ComboBox picker = new() { Width = 150, VerticalAlignment = VerticalAlignment.Center };
    private readonly TextBlock status = new() { FontSize = 11, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(10, 0, 8, 0) };
    private readonly Button revert = new() { Content = "Revert" };
    private readonly Button save = new() { Content = "Save", IsDefault = true };
    private readonly DispatcherTimer throttle;
    private bool previewPending;
    private bool showHelp = true;
    private Action<Point>? drag;
    private Size size;

    private static readonly Color Cyan = Color.FromRgb(0x32, 0xAD, 0xE6), Orange = Color.FromRgb(0xFF, 0x95, 0x00),
        Green = Color.FromRgb(0x34, 0xC7, 0x59), Mint = Color.FromRgb(0x00, 0xC7, 0xBE), Yellow = Color.FromRgb(0xFF, 0xCC, 0x00);

    private CalibrationWindow(SceneID scene, NowPlayingService nowPlaying)
    {
        this.scene = scene;
        this.nowPlaying = nowPlaying;
        config = SceneConfig.Load(scene);
        UpdateMessage();

        Title = "Scene Geometry";
        Width = 1280; Height = 720 + BarHeight + 39;
        MinWidth = 800; MinHeight = 450 + BarHeight + 39;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;

        // Preview + handles.
        stage.Children.Add(previewView);
        stage.Children.Add(overlay);
        var area = new Grid { Background = Brushes.Black, ClipToBounds = true };
        area.Children.Add(stage);
        area.SizeChanged += (_, _) => Fit(area);
        overlay.MouseMove += (_, e) => { if (drag != null) drag(e.GetPosition(overlay)); };
        overlay.MouseLeftButtonUp += (_, _) => { drag = null; overlay.ReleaseMouseCapture(); };
        overlay.LostMouseCapture += (_, _) => drag = null;

        var root = new DockPanel();
        var bar = Bar();
        DockPanel.SetDock(bar, Dock.Bottom);
        root.Children.Add(bar);
        root.Children.Add(area);
        Content = root;

        preview.Attach(previewView);
        preview.SetArtwork(nowPlaying.State.Artwork, animated: false);
        preview.SetHistory(nowPlaying.History, animated: false);
        nowPlaying.StateChanged += OnNowPlaying;
        nowPlaying.HistoryChanged += OnHistory;
        throttle = new DispatcherTimer(TimeSpan.FromMilliseconds(60), DispatcherPriority.Background, (_, _) => FlushPreview(), Dispatcher);

        KeyDown += (_, e) =>
        {
            if (e.Key == Key.S && Keyboard.Modifiers == ModifierKeys.Control) { Save(); e.Handled = true; }
        };
        Closed += (_, _) =>
        {
            throttle.Stop();
            nowPlaying.StateChanged -= OnNowPlaying;
            nowPlaying.HistoryChanged -= OnHistory;
            preview.DetachAll();
        };
        Refresh(previewNow: true);
    }

    private int artworkID = -1;
    private void OnNowPlaying()
    {
        if (nowPlaying.State.ArtworkID == artworkID) return;
        artworkID = nowPlaying.State.ArtworkID;
        preview.SetArtwork(nowPlaying.State.Artwork, animated: false);
    }

    private void OnHistory() => preview.SetHistory(nowPlaying.History, animated: false);

    private FrameworkElement Bar()
    {
        foreach (var id in SceneIDs.All) picker.Items.Add(new ComboBoxItem { Content = id.DisplayName(), Tag = id });
        picker.SelectedIndex = Array.IndexOf(SceneIDs.All, scene);
        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedItem is ComboBoxItem { Tag: SceneID id } && id != scene) { scene = id; Reload(); }
        };

        Button B(string title, Action a, string? tip = null)
        {
            var b = new Button { Content = title, Padding = new Thickness(10, 3, 10, 3), Margin = new Thickness(5, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center, ToolTip = tip };
            b.Click += (_, _) => a();
            return b;
        }
        revert.Padding = save.Padding = new Thickness(10, 3, 10, 3);
        revert.Margin = save.Margin = new Thickness(5, 0, 0, 0);
        revert.VerticalAlignment = save.VerticalAlignment = VerticalAlignment.Center;
        revert.Click += (_, _) => Reload();
        save.Click += (_, _) => Save();
        save.ToolTip = "Ctrl+S";

        var buttons = new StackPanel { Orientation = Orientation.Horizontal, VerticalAlignment = VerticalAlignment.Center };
        buttons.Children.Add(B("Open Scene Folder", OpenFolder));
        buttons.Children.Add(B("Reload Files", ReloadFiles));
        buttons.Children.Add(B("Reset", ResetToDefault, "Delete your scene.json for this scene and use the built-in geometry"));
        buttons.Children.Add(revert);
        buttons.Children.Add(save);

        var grid = new Grid { Height = BarHeight, Margin = new Thickness(12, 0, 12, 0) };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(picker, 0); grid.Children.Add(picker);
        Grid.SetColumn(status, 1); grid.Children.Add(status);
        Grid.SetColumn(buttons, 2); grid.Children.Add(buttons);
        return new Border { Child = grid, Background = SystemColors.ControlBrush };
    }

    // MARK: Model

    private void Reload()
    {
        config = SceneConfig.Load(scene);
        dirty = false;
        UpdateMessage();
        Refresh(previewNow: true);
    }

    private void Edit(Action<SceneConfig> change)
    {
        change(config);
        dirty = true;
        Refresh();
    }

    private void Save()
    {
        if (!dirty) return;
        try
        {
            SceneAssets.Save(config, scene);
            dirty = false;
            message = $"Saved to {scene.RawValue()}\\scene.json";
            SceneAssets.NotifyChanged();
        }
        catch (Exception e)
        {
            message = $"Couldn't save: {e.Message}";
        }
        UpdateBar();
    }

    private void ResetToDefault()
    {
        SceneAssets.ResetGeometry(scene);
        Reload();
        message = "Reset to the built-in geometry";
        UpdateBar();
        SceneAssets.NotifyChanged();
    }

    private void ReloadFiles()
    {
        PlaceholderPlates.Invalidate();
        if (!dirty) config = SceneConfig.Load(scene);
        UpdateMessage();
        Refresh(previewNow: true);
        SceneAssets.NotifyChanged();
    }

    private void OpenFolder()
    {
        SceneAssets.EnsureUserDirs();
        try { Process.Start(new ProcessStartInfo("explorer.exe", $"\"{SceneAssets.UserDir(scene)}\"") { UseShellExecute = true }); }
        catch (Exception e) { Log.Info($"couldn't open folder: {e.Message}"); }
    }

    private void UpdateMessage()
    {
        bool photo = SceneAssets.Path(scene, "background.png") != null;
        message = photo ? "Using your photo plates"
                        : "Placeholder art — drop background.png into the scene folder, then Reload Files";
    }

    private void UpdateBar()
    {
        status.Text = (dirty ? "● Unsaved · " : "") + message;
        status.ToolTip = status.Text;
        revert.IsEnabled = dirty;
        save.IsEnabled = dirty;
    }

    private void Refresh(bool previewNow = false)
    {
        UpdateBar();
        if (stage.ActualWidth > 0) DrawHandles();
        previewPending = true;
        if (previewNow) FlushPreview();
        else if (!throttle.IsEnabled) throttle.Start();
    }

    private void FlushPreview()
    {
        throttle.Stop();
        if (!previewPending) return;
        previewPending = false;
        // A geometry-only reload keeps the cached plates.
        preview.Load(scene, hideBackground: false, configOverride: config.Clone());
    }

    private void Fit(FrameworkElement area)
    {
        double a = config.Aspect ?? 16.0 / 9.0;
        double w = Math.Min(area.ActualWidth, area.ActualHeight * a);
        if (w <= 0) return;
        stage.Width = w;
        stage.Height = w / a;
        size = new Size(w, w / a);
        DrawHandles();
    }

    // MARK: Handles

    private Point Pt(double[] p) => new(p[0] * size.Width, p[1] * size.Height);

    private double[] Norm(Point p) => new[]
    {
        Math.Clamp(p.X / size.Width, -0.2, 1.2),
        Math.Clamp(p.Y / size.Height, -0.2, 1.2),
    };

    private void DrawHandles()
    {
        if (size.Width <= 0) return;
        overlay.Children.Clear();
        CropGuide();

        // Stack quads (bottom-most first so the top one is grabbed first).
        if (config.Stack is { } stack)
            for (int i = stack.Length - 1; i >= 0; i--)
            {
                int k = i;
                Quad(stack[i].Corners, Orange, $"Stack {i + 1}", c => Edit(cfg => cfg.Stack![k].Corners = c));
            }
        if (config.Sleeve is { } s) Quad(s.Corners, Cyan, "Sleeve", c => Edit(cfg => cfg.Sleeve!.Corners = c));
        RecordHandles();
        FocalHandle();
        if (showHelp) Help();
    }

    private static Brush B(Color c, double a = 1) { var b = new SolidColorBrush(Color.FromArgb((byte)Math.Round(a * 255), c.R, c.G, c.B)); b.Freeze(); return b; }

    /// A quad you can reshape by its corners or move by dragging inside it.
    private void Quad(double[][] corners, Color color, string label, Action<double[][]> set)
    {
        var pts = corners.Select(Pt).ToArray();
        var poly = new Polygon
        {
            Points = new PointCollection(pts),
            Fill = B(color, 0.08),
            Stroke = B(color),
            StrokeThickness = 1.5,
            StrokeDashArray = new DoubleCollection { 4, 2.67 },
        };
        poly.MouseLeftButtonDown += (_, e) =>
        {
            var start = corners.Select(c => (double[])c.Clone()).ToArray();
            var origin = e.GetPosition(overlay);
            BeginDrag(e, p =>
            {
                double dx = (p.X - origin.X) / size.Width, dy = (p.Y - origin.Y) / size.Height;
                set(start.Select(c => new[] { c[0] + dx, c[1] + dy }).ToArray());
            });
        };
        overlay.Children.Add(poly);

        var tag = new Border
        {
            Background = B(Colors.Black, 0.55),
            CornerRadius = new CornerRadius(3),
            Padding = new Thickness(4, 0, 4, 0),
            IsHitTestVisible = false,
            Child = new TextBlock { Text = label, FontSize = 10, FontWeight = FontWeights.SemiBold, Foreground = B(color) },
        };
        Place(tag, pts[0].X + 4, pts[0].Y - 18);
        overlay.Children.Add(tag);

        for (int k = 0; k < pts.Length; k++)
        {
            int i = k;
            Handle(pts[k], color, p =>
            {
                var next = corners.Select(c => (double[])c.Clone()).ToArray();
                next[i] = Norm(p);
                set(next);
            });
        }
    }

    private void RecordHandles()
    {
        var r = config.Record;
        var center = Pt(r.Center);
        double rx = r.RadiusX * size.Width, ry = r.RadiusY * size.Height;
        double labelR = rx * (r.LabelRatio ?? 0.33);
        var tilt = new RotateTransform(r.TiltDeg ?? 0, center.X, center.Y);
        var ellipse = new Path
        {
            Data = new EllipseGeometry(center, rx, ry),
            Stroke = B(Green), StrokeThickness = 1.5, StrokeDashArray = new DoubleCollection { 4, 2.67 },
            RenderTransform = tilt, IsHitTestVisible = false,
        };
        var labelEllipse = new Path
        {
            Data = new EllipseGeometry(center, labelR, labelR * ry / Math.Max(1e-6, rx)),
            Stroke = B(Green, 0.7), StrokeThickness = 1, StrokeDashArray = new DoubleCollection { 3, 3 },
            RenderTransform = tilt, IsHitTestVisible = false,
        };
        overlay.Children.Add(ellipse);
        overlay.Children.Add(labelEllipse);

        // Center: moves the record.
        Handle(center, Green, p => Edit(c => c.Record.Center = Norm(p)), 14);
        // Width.
        Handle(new Point(center.X + rx, center.Y), Green,
            p => Edit(c => c.Record.RadiusX = Math.Max(0.01, Math.Abs(p.X - center.X) / size.Width)));
        // Height (squash = perspective).
        Handle(new Point(center.X, center.Y + ry), Green,
            p => Edit(c => c.Record.RadiusY = Math.Max(0.005, Math.Abs(p.Y - center.Y) / size.Height)));
        // Label size.
        Handle(new Point(center.X - labelR, center.Y), Mint,
            p => Edit(c => c.Record.LabelRatio = Math.Min(0.6, Math.Max(0.1, Math.Abs(center.X - p.X) / Math.Max(1, rx)))), 8);
    }

    private void FocalHandle()
    {
        var f = Pt(config.FocalPoint ?? new[] { 0.5, 0.5 });
        var cross = new Path
        {
            Data = Geometry.Parse(FormattableString.Invariant($"M{f.X - 12},{f.Y} L{f.X + 12},{f.Y} M{f.X},{f.Y - 12} L{f.X},{f.Y + 12}")),
            Stroke = B(Yellow), StrokeThickness = 1.5, IsHitTestVisible = false,
        };
        overlay.Children.Add(cross);
        Handle(f, Yellow, p => Edit(c => c.FocalPoint = Norm(p)), 9);
    }

    /// What the main display shows of the plate (aspect-fill around the focal point).
    private void CropGuide()
    {
        var screen = Forms.Screen.PrimaryScreen?.Bounds ?? new System.Drawing.Rectangle(0, 0, 16, 9);
        double plateAspect = size.Width / Math.Max(1, size.Height);
        double screenAspect = screen.Width / (double)Math.Max(1, screen.Height);
        var f = config.FocalPoint ?? new[] { 0.5, 0.5 };
        var rect = new Rect(0, 0, size.Width, size.Height);
        if (screenAspect < plateAspect)
        {
            double w = size.Height * screenAspect;
            rect.Width = w;
            rect.X = Math.Min(size.Width - w, Math.Max(0, f[0] * size.Width - w / 2));
        }
        else if (screenAspect > plateAspect)
        {
            double h = size.Width / screenAspect;
            rect.Height = h;
            rect.Y = Math.Min(size.Height - h, Math.Max(0, f[1] * size.Height - h / 2));
        }
        var geo = new GeometryGroup { FillRule = FillRule.EvenOdd };
        geo.Children.Add(new RectangleGeometry(new Rect(0, 0, size.Width, size.Height)));
        geo.Children.Add(new RectangleGeometry(rect));
        overlay.Children.Add(new Path { Data = geo, Fill = B(Colors.Black, 0.45), IsHitTestVisible = false });
    }

    private void Handle(Point p, Color color, Action<Point> moved, double s = 11)
    {
        var dot = new Grid { Width = s + 12, Height = s + 12, Background = Brushes.Transparent, Cursor = Cursors.Hand };
        dot.Children.Add(new Ellipse { Width = s, Height = s, Fill = B(color), Stroke = B(Colors.Black, 0.7), StrokeThickness = 1 });
        Place(dot, p.X - (s + 12) / 2, p.Y - (s + 12) / 2);
        dot.MouseLeftButtonDown += (_, e) => BeginDrag(e, moved);
        overlay.Children.Add(dot);
    }

    private void BeginDrag(MouseButtonEventArgs e, Action<Point> handler)
    {
        e.Handled = true;
        drag = handler;
        overlay.CaptureMouse();
    }

    private static void Place(UIElement el, double x, double y)
    {
        Canvas.SetLeft(el, x);
        Canvas.SetTop(el, y);
    }

    private void Help()
    {
        var panel = new StackPanel();
        void Line(string t, bool bold = false) => panel.Children.Add(new TextBlock
        {
            Text = t, FontSize = 11, Foreground = Brushes.White, FontWeight = bold ? FontWeights.Bold : FontWeights.Normal,
            Margin = new Thickness(0, 0, 0, 3), TextWrapping = TextWrapping.Wrap,
        });
        Line("Drag the dots to line the live layers up with your photo.", bold: true);
        Line("Cyan: sleeve corners · Orange: stack sleeves · Green: record (center, width, height) · Mint: label size");
        Line("Yellow: focal point, kept on screen; the shaded area is what your main display crops off.");
        Line("Drag inside a quad to move it. Ctrl+S saves.");
        var box = new Border
        {
            Child = panel,
            Background = B(Colors.Black, 0.6),
            CornerRadius = new CornerRadius(6),
            Padding = new Thickness(8),
            MaxWidth = Math.Max(200, size.Width - 20),
            ToolTip = "Click to hide",
            Cursor = Cursors.Hand,
        };
        box.MouseLeftButtonDown += (_, e) => { e.Handled = true; showHelp = false; DrawHandles(); };
        Place(box, 10, 10);
        overlay.Children.Add(box);
    }
}
