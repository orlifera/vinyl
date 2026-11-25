using System;
using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Effects;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using Microsoft.Win32;
using Vinyl.Core;

namespace Vinyl.Windows;

/// Light/dark palette following the Windows app theme, plus the accent colour.
internal sealed record Theme(Color Background, Color Border, Color Primary, Color Secondary, Color Accent, Color Divider, Color CoverPlaceholder)
{
    public static Theme Current
    {
        get
        {
            bool light = true;
            try
            {
                using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
                light = k?.GetValue("AppsUseLightTheme") is not int v || v != 0;
            }
            catch { }
            var accent = Color.FromRgb(0x00, 0x67, 0xC0);
            try
            {
                var c = new global::Windows.UI.ViewManagement.UISettings().GetColorValue(
                    light ? global::Windows.UI.ViewManagement.UIColorType.AccentDark1 : global::Windows.UI.ViewManagement.UIColorType.AccentLight2);
                accent = Color.FromRgb(c.R, c.G, c.B);
            }
            catch { }
            return light
                ? new Theme(Color.FromRgb(0xF9, 0xF9, 0xF9), Color.FromArgb(0x24, 0, 0, 0), Color.FromRgb(0x1A, 0x1A, 0x1A),
                            Color.FromRgb(0x6B, 0x6B, 0x6B), accent, Color.FromArgb(0x1F, 0, 0, 0), Color.FromRgb(0xE4, 0xE4, 0xE4))
                : new Theme(Color.FromRgb(0x2C, 0x2C, 0x2C), Color.FromArgb(0x40, 0, 0, 0), Color.FromRgb(0xFF, 0xFF, 0xFF),
                            Color.FromRgb(0xA8, 0xA8, 0xA8), accent, Color.FromArgb(0x24, 0xFF, 0xFF, 0xFF), Color.FromRgb(0x29, 0x29, 0x29));
        }
    }

    public static Brush B(Color c) { var b = new SolidColorBrush(c); b.Freeze(); return b; }
}

/// The tray flyout: now playing, scene switcher, options. Mirrors the Mac app's menu bar panel.
internal sealed class MenuPanel : Window
{
    private readonly Settings settings;
    private readonly NowPlayingService nowPlaying;
    private readonly Action openCalibration;
    private readonly bool preview;
    private Theme theme = Theme.Current;
    private readonly DispatcherTimer tick;
    private NowPlayingCard? card;
    private readonly StackPanel rows = new();

    /// When the panel last closed by losing focus (a tray click that closed it shouldn't reopen it).
    public DateTime LastDeactivated { get; private set; }

    public MenuPanel(Settings settings, NowPlayingService nowPlaying, Action openCalibration, bool preview = false)
    {
        this.settings = settings;
        this.nowPlaying = nowPlaying;
        this.openCalibration = openCalibration;
        this.preview = preview;

        Title = preview ? "Vinyl menu preview" : "Vinyl";
        Width = 300;
        SizeToContent = SizeToContent.Height;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = preview;
        Topmost = !preview;
        if (!preview)
        {
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            Background = Brushes.Transparent;
        }
        UseLayoutRounding = true;
        TextOptions.SetTextFormattingMode(this, TextFormattingMode.Display);

        tick = new DispatcherTimer(TimeSpan.FromSeconds(0.5), DispatcherPriority.Normal, (_, _) => card?.Update(), Dispatcher) { IsEnabled = false };
        nowPlaying.StateChanged += OnState;
        settings.Changed += OnSettings;

        Deactivated += (_, _) =>
        {
            if (preview) return;
            LastDeactivated = DateTime.UtcNow;
            Hide();
        };
        IsVisibleChanged += (_, _) =>
        {
            nowPlaying.MenuVisible = IsVisible;
            if (IsVisible) { Build(); tick.Start(); } else tick.Stop();
        };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape && !preview) Hide();
            if (e.Key == Key.Q && Keyboard.Modifiers == ModifierKeys.Control) Application.Current.Shutdown();
        };
        Build();
    }

    private void OnState() { if (IsVisible) { card?.Update(); } }
    private void OnSettings(string _) { if (IsVisible) BuildRows(); }

    private void Build()
    {
        theme = Theme.Current;
        var root = new StackPanel { Margin = new Thickness(0, 6, 0, 6) };
        card = new NowPlayingCard(nowPlaying, theme) { Margin = new Thickness(14, 8, 14, 10) };
        // `rows` is reused across rebuilds; detach it from the previous root first.
        (rows.Parent as Panel)?.Children.Remove(rows);
        root.Children.Add(card);
        root.Children.Add(rows);
        BuildRows();

        var chrome = new Border
        {
            Background = Theme.B(theme.Background),
            BorderBrush = Theme.B(theme.Border),
            BorderThickness = new Thickness(1),
            CornerRadius = new CornerRadius(8),
            Child = root,
        };
        if (!preview)
        {
            chrome.Margin = new Thickness(12);
            chrome.Effect = new DropShadowEffect { BlurRadius = 16, ShadowDepth = 4, Direction = 270, Opacity = 0.28, Color = Colors.Black };
        }
        else Background = Theme.B(theme.Background);
        Content = chrome;
        card.Update();
    }

    private void BuildRows()
    {
        rows.Children.Clear();
        Divider();
        Header("Scene");
        foreach (var id in SceneIDs.All)
        {
            var captured = id;
            Row(id.DisplayName(), check: settings.Scene == id, enabled: id.IsAvailable(), action: () => settings.Scene = captured);
        }

        Divider();
        Row("Hide background", check: settings.HideBackground, action: () => settings.HideBackground = !settings.HideBackground,
            tip: "Show only the turntable and sleeve over your own wallpaper");
        Row("Pause spinning in Energy Saver", check: settings.PauseInLowPower, action: () => settings.PauseInLowPower = !settings.PauseInLowPower,
            tip: "Applies to Listening Room and After Hours");

        Divider();
        Header("Show on");
        foreach (var mode in DisplayModes.All)
        {
            var captured = mode;
            Row(mode.DisplayName(), check: settings.DisplayMode == mode, action: () => settings.DisplayMode = captured);
        }

        Divider();
        Row(settings.LoginItemNeedsApproval ? "Launch at login (enable in Settings…)" : "Launch at login",
            check: settings.LaunchAtLogin, action: () =>
            {
                if (settings.LoginItemNeedsApproval) Settings.OpenStartupSettings();
                else settings.SetLaunchAtLogin(!settings.LaunchAtLogin);
                BuildRows();
            });
        Row("Edit scene geometry…", action: () => { Close(); openCalibration(); });
        Row("About Vinyl", action: () =>
        {
            Close();
            var version = typeof(MenuPanel).Assembly.GetName().Version;
            MessageBox.Show($"Vinyl {version?.ToString(3)}\n\nA turntable on your desktop for whatever Spotify or Apple Music is playing.\n\nPersonal project, not affiliated with Spotify or Apple.",
                "About Vinyl", MessageBoxButton.OK, MessageBoxImage.None);
        });
        Row("Quit Vinyl", trailing: "Ctrl+Q", action: () => Application.Current.Shutdown());
    }

    private new void Close()
    {
        if (preview) return;
        Hide();
    }

    private void Divider() => rows.Children.Add(new Border
    {
        Height = 1,
        Background = Theme.B(theme.Divider),
        Margin = new Thickness(14, 5, 14, 5),
    });

    private void Header(string title) => rows.Children.Add(new TextBlock
    {
        Text = title,
        FontSize = 11,
        FontWeight = FontWeights.SemiBold,
        Foreground = Theme.B(theme.Secondary),
        Margin = new Thickness(14, 2, 14, 2),
    });

    /// Native-looking menu row: checkmark column, title, optional trailing text, accent hover.
    private void Row(string title, Action action, bool check = false, bool enabled = true, string? trailing = null, string? tip = null)
    {
        var mark = new TextBlock
        {
            Text = "",                       // Segoe Fluent/MDL2 checkmark
            FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
            FontSize = 10,
            Width = 12,
            Opacity = check ? 1 : 0,
            VerticalAlignment = VerticalAlignment.Center,
            Margin = new Thickness(0, 0, 6, 0),
        };
        var label = new TextBlock { Text = title, FontSize = 13, VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis };
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(mark, 0); grid.Children.Add(mark);
        Grid.SetColumn(label, 1); grid.Children.Add(label);
        TextBlock? trail = null;
        if (trailing != null)
        {
            trail = new TextBlock { Text = trailing, FontSize = 13, Margin = new Thickness(8, 0, 0, 0), VerticalAlignment = VerticalAlignment.Center };
            Grid.SetColumn(trail, 2); grid.Children.Add(trail);
        }
        var row = new Border
        {
            CornerRadius = new CornerRadius(5),
            Padding = new Thickness(8, 4, 8, 4),
            Margin = new Thickness(5, 0, 5, 0),
            Background = Brushes.Transparent,
            Child = grid,
            ToolTip = tip,
            Cursor = enabled ? Cursors.Arrow : Cursors.No,
        };
        void Paint(bool hover)
        {
            bool hi = hover && enabled;
            row.Background = hi ? Theme.B(theme.Accent) : Brushes.Transparent;
            var fg = hi ? Colors.White : enabled ? theme.Primary : Color.FromArgb(0x8C, theme.Secondary.R, theme.Secondary.G, theme.Secondary.B);
            mark.Foreground = label.Foreground = Theme.B(fg);
            if (trail != null) trail.Foreground = Theme.B(hi ? Color.FromArgb(0xBF, 0xFF, 0xFF, 0xFF) : theme.Secondary);
        }
        Paint(false);
        row.MouseEnter += (_, _) => Paint(true);
        row.MouseLeave += (_, _) => Paint(false);
        row.MouseLeftButtonUp += (_, e) =>
        {
            if (!enabled) return;
            e.Handled = true;
            action();
        };
        rows.Children.Add(row);
    }

    /// Shows the panel next to the tray icon, above (or beside) the taskbar.
    public void ShowNearCursor()
    {
        Native.GetCursorPos(out var cursor);
        var monitor = Native.MonitorFromPoint(cursor, Native.MONITOR_DEFAULTTONEAREST);
        var info = new Native.MONITORINFOEX { cbSize = System.Runtime.InteropServices.Marshal.SizeOf<Native.MONITORINFOEX>() };
        Native.GetMonitorInfo(monitor, ref info);
        Native.GetDpiForMonitor(monitor, 0, out uint dpi, out _);
        double scale = dpi > 0 ? dpi / 96.0 : 1;

        Left = -32000; Top = -32000;
        Show();
        UpdateLayout();
        var hwnd = new WindowInteropHelper(this).Handle;
        int w = (int)Math.Ceiling(ActualWidth * scale), h = (int)Math.Ceiling(ActualHeight * scale);
        var work = info.rcWork; var mon = info.rcMonitor;
        int x = cursor.X - w / 2, y;
        if (work.Bottom < mon.Bottom) y = work.Bottom - h;            // taskbar at the bottom
        else if (work.Top > mon.Top) y = work.Top;                     // top
        else if (work.Left > mon.Left) { x = work.Left; y = cursor.Y - h / 2; }      // left
        else if (work.Right < mon.Right) { x = work.Right - w; y = cursor.Y - h / 2; } // right
        else y = work.Bottom - h;
        x = Math.Clamp(x, work.Left, Math.Max(work.Left, work.Right - w));
        y = Math.Clamp(y, work.Top, Math.Max(work.Top, work.Bottom - h));
        Native.SetWindowPos(hwnd, IntPtr.Zero, x, y, 0, 0, Native.SWP_NOSIZE | Native.SWP_NOZORDER);
        Activate();
        Native.SetForegroundWindow(hwnd);
    }
}

/// Cover, title, artist, progress, and the source app.
internal sealed class NowPlayingCard : StackPanel
{
    private readonly NowPlayingService nowPlaying;
    private readonly Theme theme;
    private readonly Border cover;
    private readonly Image coverImage = new() { Stretch = Stretch.UniformToFill };
    private readonly TextBlock note;
    private readonly TextBlock title;
    private readonly TextBlock subtitle;
    private readonly Image sourceIcon = new() { Width = 18, Height = 18, VerticalAlignment = VerticalAlignment.Center };
    private readonly Grid progressRow = new();
    private readonly Border progressFill;
    private readonly TextBlock elapsed, duration;
    private int shownArtworkID = -1;
    private PlayerSource? shownSource;

    public NowPlayingCard(NowPlayingService nowPlaying, Theme theme)
    {
        this.nowPlaying = nowPlaying;
        this.theme = theme;

        note = new TextBlock
        {
            Text = "",                   // music note
            FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
            FontSize = 16,
            Foreground = Theme.B(theme.Secondary),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center,
        };
        var coverGrid = new Grid();
        coverGrid.Children.Add(note);
        coverGrid.Children.Add(coverImage);
        cover = new Border
        {
            Width = 46, Height = 46,
            CornerRadius = new CornerRadius(5),
            Background = Theme.B(theme.CoverPlaceholder),
            Child = coverGrid,
            Effect = new DropShadowEffect { BlurRadius = 4, ShadowDepth = 1, Direction = 270, Opacity = 0.25 },
        };
        coverImage.Clip = new RectangleGeometry(new Rect(0, 0, 46, 46), 5, 5);

        title = new TextBlock { FontSize = 13, FontWeight = FontWeights.SemiBold, Foreground = Theme.B(theme.Primary), TextTrimming = TextTrimming.CharacterEllipsis };
        subtitle = new TextBlock { FontSize = 11, Foreground = Theme.B(theme.Secondary), TextTrimming = TextTrimming.CharacterEllipsis, Margin = new Thickness(0, 2, 0, 0) };
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(10, 0, 8, 0) };
        text.Children.Add(title);
        text.Children.Add(subtitle);

        var top = new Grid();
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        top.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        Grid.SetColumn(cover, 0); top.Children.Add(cover);
        Grid.SetColumn(text, 1); top.Children.Add(text);
        Grid.SetColumn(sourceIcon, 2); top.Children.Add(sourceIcon);
        Children.Add(top);

        // Progress.
        var bar = new Grid { Height = 3, Margin = new Thickness(0, 8, 0, 3) };
        bar.Children.Add(new Border { CornerRadius = new CornerRadius(1.5), Background = Theme.B(WithAlpha(theme.Primary, 0.12)) });
        progressFill = new Border { CornerRadius = new CornerRadius(1.5), Background = Theme.B(WithAlpha(theme.Primary, 0.55)), HorizontalAlignment = HorizontalAlignment.Left, Width = 3 };
        bar.Children.Add(progressFill);
        elapsed = TimeText(HorizontalAlignment.Left);
        duration = TimeText(HorizontalAlignment.Right);
        var times = new Grid();
        times.Children.Add(elapsed);
        times.Children.Add(duration);
        progressRow.Children.Add(new StackPanel { Children = { bar, times } });
        Children.Add(progressRow);
        bar.SizeChanged += (_, _) => Update();
    }

    private TextBlock TimeText(HorizontalAlignment a)
    {
        var t = new TextBlock { FontSize = 10, Foreground = Theme.B(theme.Secondary), HorizontalAlignment = a };
        Typography.SetNumeralAlignment(t, FontNumeralAlignment.Tabular);
        return t;
    }

    private static Color WithAlpha(Color c, double a) => Color.FromArgb((byte)Math.Round(a * 255), c.R, c.G, c.B);

    public void Update()
    {
        var s = nowPlaying.State;
        title.Text = s.Source == null ? "Nothing playing" : s.Title;
        subtitle.Text = Subtitle(s);

        if (s.ArtworkID != shownArtworkID)
        {
            shownArtworkID = s.ArtworkID;
            coverImage.Source = s.Artwork == null ? null : Decode(s.Artwork);
            note.Visibility = coverImage.Source == null ? Visibility.Visible : Visibility.Collapsed;
        }
        if (s.Source != shownSource)
        {
            shownSource = s.Source;
            sourceIcon.Source = s.Source is { } src ? AppIcons.For(src) : null;
            sourceIcon.ToolTip = s.Source?.DisplayName();
            sourceIcon.Visibility = sourceIcon.Source == null ? Visibility.Collapsed : Visibility.Visible;
        }

        if (s.Source != null && s.Duration > 0)
        {
            progressRow.Visibility = Visibility.Visible;
            double e = s.Elapsed();
            double width = Math.Max(0, ((FrameworkElement)progressFill.Parent).ActualWidth);
            progressFill.Width = Math.Max(3, width * Math.Clamp(e / s.Duration, 0, 1));
            elapsed.Text = Time(e);
            duration.Text = Time(s.Duration);
        }
        else progressRow.Visibility = Visibility.Collapsed;
    }

    private static string Subtitle(NowPlayingState s)
    {
        if (s.Source == null) return "Play something in Spotify or Apple Music";
        var who = s.Artist.Length == 0 ? s.Album : s.Artist;
        return s.IsPlaying ? who : $"Paused · {who}";
    }

    public static string Time(double t)
    {
        int s = (int)Math.Floor(t);
        return s >= 3600 ? $"{s / 3600}:{s / 60 % 60:00}:{s % 60:00}" : $"{s / 60}:{s % 60:00}";
    }

    private static BitmapSource? Decode(Artwork art)
    {
        try
        {
            var img = new BitmapImage();
            img.BeginInit();
            img.StreamSource = new System.IO.MemoryStream(art.Data);
            img.DecodePixelWidth = 138;
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.EndInit();
            img.Freeze();
            return img;
        }
        catch { return null; }
    }
}

/// The source app's icon (from its running process), cached.
internal static class AppIcons
{
    private static readonly System.Collections.Generic.Dictionary<PlayerSource, ImageSource?> cache = new();

    public static ImageSource? For(PlayerSource source)
    {
        if (cache.TryGetValue(source, out var cached) && cached != null) return cached;
        ImageSource? icon = null;
        var names = source == PlayerSource.Spotify ? new[] { "Spotify" } : new[] { "AppleMusic", "Music", "iTunes" };
        foreach (var name in names)
        {
            foreach (var p in Process.GetProcessesByName(name))
            {
                try
                {
                    var path = p.MainModule?.FileName;
                    if (path == null) continue;
                    using var ico = System.Drawing.Icon.ExtractAssociatedIcon(path);
                    if (ico == null) continue;
                    var bs = Imaging.CreateBitmapSourceFromHIcon(ico.Handle, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
                    bs.Freeze();
                    icon = bs;
                    break;
                }
                catch { /* Store apps' folders may not be readable. */ }
                finally { p.Dispose(); }
            }
            if (icon != null) break;
        }
        cache[source] = icon;
        return icon;
    }
}
