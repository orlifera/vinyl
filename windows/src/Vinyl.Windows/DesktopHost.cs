using System;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using Vinyl.Core;
using Forms = System.Windows.Forms;

namespace Vinyl.Windows;

/// One borderless window per screen, under the desktop icons and every app.
internal sealed class DesktopHost
{
    private readonly Settings settings;
    private readonly NowPlayingService nowPlaying;
    private readonly SystemMonitor system;
    private readonly SceneController scene = new();
    private readonly List<(DesktopWindow window, SceneView view, Native.RECT bounds, IntPtr monitor)> windows = new();

    private bool isPlaying;
    private bool lowPowerPause;
    private int artworkID = -1;
    private Artwork? historyTop;

    public DesktopHost(Settings settings, NowPlayingService nowPlaying, SystemMonitor system)
    {
        this.settings = settings;
        this.nowPlaying = nowPlaying;
        this.system = system;

        settings.Changed += name =>
        {
            switch (name)
            {
                case nameof(Settings.Scene):
                    scene.Load(settings.Scene, settings.HideBackground);
                    break;
                // Window backgrounds change with these, so rebuild the windows.
                case nameof(Settings.HideBackground):
                case nameof(Settings.DisplayMode):
                    Rebuild();
                    break;
                case nameof(Settings.IsLowPowerMode):
                case nameof(Settings.PauseInLowPower):
                    UpdateLowPower();
                    break;
            }
        };

        // Photo plates or scene.json changed (calibration window).
        SceneAssets.Changed += () => Application.Current.Dispatcher.BeginInvoke(() =>
            scene.Load(settings.Scene, settings.HideBackground));

        nowPlaying.StateChanged += () =>
        {
            var s = nowPlaying.State;
            if (s.IsPlaying != isPlaying)
            {
                isPlaying = s.IsPlaying;
                scene.SetSpinning(isPlaying);
            }
            if (s.ArtworkID != artworkID)
            {
                artworkID = s.ArtworkID;
                scene.SetArtwork(s.Artwork);
            }
        };

        nowPlaying.HistoryChanged += () =>
        {
            var images = nowPlaying.History;
            var top = images.Count > 0 ? images[0] : null;
            bool pushed = top != null && !ReferenceEquals(top, historyTop);
            historyTop = top;
            scene.SetHistory(images, animated: true, pushed: pushed);
        };

        system.PauseChanged += UpdateSuspension;
        system.WindowsChanged += UpdateSuspension;
        system.DesktopChanged += Rebuild;
        system.AppearanceChanged += UpdateBackdrops;

        lowPowerPause = settings.IsLowPowerMode && settings.PauseInLowPower;
        Rebuild();
    }

    private void UpdateLowPower()
    {
        bool pause = settings.IsLowPowerMode && settings.PauseInLowPower;
        if (pause == lowPowerPause) return;
        lowPowerPause = pause;
        scene.SetLowPowerPause(pause);
    }

    // MARK: Sleep / lock / occlusion

    private void UpdateSuspension()
    {
        foreach (var w in windows)
        {
            bool covered = SystemMonitor.IsCovered(w.bounds, w.monitor);
            w.view.SetSuspended(system.SystemPaused || covered);
        }
    }

    private void UpdateBackdrops()
    {
        if (!settings.HideBackground) return;
        foreach (var w in windows)
        {
            var (color, image) = Wallpaper.For(w.bounds, w.bounds.Width);
            w.view.SetBackdrop(color, image);
        }
    }

    // MARK: Windows

    private IEnumerable<Forms.Screen> TargetScreens
    {
        get
        {
            var primary = Forms.Screen.PrimaryScreen;
            if (settings.DisplayMode == DisplayMode.Main && primary != null) return new[] { primary };
            return Forms.Screen.AllScreens;
        }
    }

    public void Rebuild()
    {
        scene.DetachAll();
        foreach (var w in windows) w.window.Close();
        windows.Clear();

        var screens = TargetScreens.ToArray();
        if (screens.Length == 0) return;
        double maxW = screens.Max(s => (double)s.Bounds.Width);
        SceneAssets.MaxScreenPixelWidth = maxW;
        // Plates are drawn at 2× plate points; bake no finer than the largest screen needs.
        float bakeScale = (float)Math.Clamp(screens.Max(s => Math.Max(s.Bounds.Width / 1920.0, s.Bounds.Height / 1080.0)), 0.75, 2.0);

        var host = DesktopWindow.FindDesktopHost();
        Log.Info(host == IntPtr.Zero ? "no WorkerW found; using a bottom-most window" : $"desktop host 0x{host.ToInt64():X}");
        bool hide = settings.HideBackground;

        foreach (var screen in screens)
        {
            var b = screen.Bounds;
            var bounds = new Native.RECT { Left = b.Left, Top = b.Top, Right = b.Right, Bottom = b.Bottom };
            var view = new SceneView();
            view.SetSpinning(isPlaying);
            view.SetLowPowerPause(lowPowerPause);
            if (hide)
            {
                var (color, image) = Wallpaper.For(bounds, b.Width);
                view.SetBackdrop(color, image);
            }
            var window = new DesktopWindow(view);
            window.AttachToDesktop(host, bounds);
            var monitor = Native.MonitorFromPoint(new Native.POINT { X = b.Left + b.Width / 2, Y = b.Top + b.Height / 2 }, Native.MONITOR_DEFAULTTONEAREST);
            windows.Add((window, view, bounds, monitor));
            scene.Attach(view);
        }

        bool reuse = scene.Content != null && scene.Scene == settings.Scene && scene.HideBackground == hide
                     && Math.Abs(scene.BakeScale - bakeScale) < 0.01;
        scene.BakeScale = bakeScale;
        if (!reuse) scene.Load(settings.Scene, hide);
        UpdateSuspension();
    }
}

/// A scene window parented to the desktop's WorkerW (under the icons), or, if Explorer's desktop
/// can't be found, a bottom-most window.
internal sealed class DesktopWindow : Window
{
    private IntPtr hwnd;
    private bool bottomMost;
    private DesktopSurface? surface;

    public DesktopWindow(SceneView view)
    {
        Title = "Vinyl Desktop";
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        ShowInTaskbar = false;
        ShowActivated = false;
        Focusable = false;
        IsHitTestVisible = false;
        Background = Brushes.Black;
        WindowStartupLocation = WindowStartupLocation.Manual;
        Left = -32000; Top = -32000; Width = 64; Height = 64;
        Content = view;
    }

    /// Asks Explorer for the WorkerW that sits behind the desktop icons.
    public static IntPtr FindDesktopHost()
    {
        var progman = Native.FindWindow("Progman", null);
        if (progman == IntPtr.Zero) return IntPtr.Zero;
        // Undocumented: makes Explorer create a WorkerW between the wallpaper and the icons.
        Native.SendMessageTimeout(progman, 0x052C, new IntPtr(0xD), new IntPtr(0x1), 0, 1000, out _);
        Native.SendMessageTimeout(progman, 0x052C, IntPtr.Zero, IntPtr.Zero, 0, 1000, out _);

        // Windows 11 24H2 and later: the WorkerW is a child of Progman, behind SHELLDLL_DefView.
        // The scene goes between the two, on a surface of its own (see DesktopSurface).
        var child = Native.FindWindowEx(progman, IntPtr.Zero, "WorkerW", null);
        if (child != IntPtr.Zero) return Native.FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero ? progman : child;

        // Earlier: the top-level WorkerW right after the one that hosts SHELLDLL_DefView.
        IntPtr workerw = IntPtr.Zero;
        Native.EnumWindows((top, _) =>
        {
            if (Native.FindWindowEx(top, IntPtr.Zero, "SHELLDLL_DefView", null) != IntPtr.Zero)
            {
                var w = Native.FindWindowEx(IntPtr.Zero, top, "WorkerW", null);
                if (w != IntPtr.Zero) { workerw = w; return false; }
            }
            return true;
        }, IntPtr.Zero);
        return workerw;
    }

    public void AttachToDesktop(IntPtr host, Native.RECT bounds)
    {
        hwnd = new WindowInteropHelper(this).EnsureHandle();
        long ex = Native.GetWindowLongPtr(hwnd, Native.GWL_EXSTYLE).ToInt64();
        ex = (ex | Native.WS_EX_TOOLWINDOW | Native.WS_EX_NOACTIVATE | Native.WS_EX_TRANSPARENT) & ~Native.WS_EX_APPWINDOW;
        Native.SetWindowLongPtr(hwnd, Native.GWL_EXSTYLE, new IntPtr(ex));
        const uint flags = Native.SWP_NOACTIVATE | Native.SWP_FRAMECHANGED | Native.SWP_SHOWWINDOW;

        if (host != IntPtr.Zero)
        {
            long style = Native.GetWindowLongPtr(hwnd, Native.GWL_STYLE).ToInt64();
            style = (style & ~(Native.WS_POPUP | Native.WS_CAPTION | Native.WS_THICKFRAME)) | Native.WS_CHILD;
            Native.SetWindowLongPtr(hwnd, Native.GWL_STYLE, new IntPtr(style));
            var p = new Native.POINT { X = bounds.Left, Y = bounds.Top };
            Native.ScreenToClient(host, ref p);
            if (Native.ClassName(host) == "Progman")
            {
                surface = new DesktopSurface(host, p, bounds);
                host = surface.Handle;
                p = default;
            }
            Native.SetParent(hwnd, host);
            Native.SetWindowPos(hwnd, IntPtr.Zero, p.X, p.Y, bounds.Width, bounds.Height, flags | Native.SWP_NOZORDER);
            Show();
            Native.SetWindowPos(hwnd, IntPtr.Zero, p.X, p.Y, bounds.Width, bounds.Height, flags | Native.SWP_NOZORDER);
        }
        else
        {
            bottomMost = true;
            HwndSource.FromHwnd(hwnd)?.AddHook(KeepAtBottom);
            Show();
            Native.SetWindowPos(hwnd, Native.HWND_BOTTOM, bounds.Left, bounds.Top, bounds.Width, bounds.Height, flags);
        }
    }

    protected override void OnClosed(EventArgs e)
    {
        base.OnClosed(e);
        surface?.DestroyHandle();
        surface = null;
    }

    private IntPtr KeepAtBottom(IntPtr h, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (bottomMost && msg == Native.WM_WINDOWPOSCHANGING && lParam != IntPtr.Zero)
        {
            var pos = System.Runtime.InteropServices.Marshal.PtrToStructure<Native.WINDOWPOS>(lParam);
            if ((pos.flags & Native.SWP_NOZORDER) == 0)
            {
                pos.hwndInsertAfter = Native.HWND_BOTTOM;
                System.Runtime.InteropServices.Marshal.StructureToPtr(pos, lParam, false);
            }
        }
        return IntPtr.Zero;
    }
}

/// From Windows 11 24H2 on, Explorer's desktop has no surface to draw on, so a normal window inside it
/// exists but can't be seen. A layered window brings its own surface, and WPF won't make one, so this
/// plain window holds the scene, right under the icons.
internal sealed class DesktopSurface : Forms.NativeWindow
{
    public DesktopSurface(IntPtr progman, Native.POINT at, Native.RECT bounds)
    {
        const long clipChildren = 0x02000000L;
        CreateHandle(new Forms.CreateParams
        {
            Caption = "Vinyl Surface",
            Parent = progman,
            X = at.X, Y = at.Y, Width = bounds.Width, Height = bounds.Height,
            Style = unchecked((int)(Native.WS_CHILD | clipChildren)),
            ExStyle = unchecked((int)(Native.WS_EX_LAYERED | Native.WS_EX_TRANSPARENT | Native.WS_EX_NOACTIVATE | Native.WS_EX_TOOLWINDOW)),
        });
        Native.SetLayeredWindowAttributes(Handle, 0, 255, 2 /* LWA_ALPHA */);
        var icons = Native.FindWindowEx(progman, IntPtr.Zero, "SHELLDLL_DefView", null);
        Native.SetWindowPos(Handle, icons, at.X, at.Y, bounds.Width, bounds.Height, Native.SWP_NOACTIVATE | Native.SWP_SHOWWINDOW);
    }
}
