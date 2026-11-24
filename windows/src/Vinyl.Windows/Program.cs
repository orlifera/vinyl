using System;
using System.IO;
using System.Threading;
using System.Windows;
using System.Windows.Threading;
using Vinyl.Core;

namespace Vinyl.Windows;

/// Vinyl for Windows: an animated turntable as the desktop background for whatever Spotify or
/// Apple Music is playing. A notification-area app with no taskbar button.
///
/// Debug switches (environment variables), as on the Mac:
///   VINYL_TRACE_SPIN=1          logs spin ramps, now-playing changes, suspend/resume (to %LOCALAPPDATA%\Vinyl\vinyl.log)
///   VINYL_SIMULATE_LOW_POWER=1  pretends Energy Saver is on
///   VINYL_DUMP_PLATES=&lt;dir&gt;     writes every scene's drawn plates (and a composited frame) as PNGs, then quits
///   VINYL_CALIBRATE=1           opens the scene geometry window at launch
///   VINYL_PREVIEW_MENU=1        shows the menu panel in a normal window
internal static class Program
{
    private static Mutex? instance;

    [STAThread]
    private static int Main()
    {
        ConfigureLogging();

        if (Environment.GetEnvironmentVariable("VINYL_DUMP_PLATES") is { Length: > 0 } dir)
        {
            PlaceholderPlates.Dump(dir);
            PlateDump.Frames(dir);
            return 0;
        }

        instance = new Mutex(true, @"Local\Vinyl.Desktop", out bool first);
        if (!first)
        {
            Log.Info("already running");
            return 0;
        }

        var app = new Application { ShutdownMode = ShutdownMode.OnExplicitShutdown };
        app.DispatcherUnhandledException += (_, e) =>
        {
            // Keep the desktop alive; a wallpaper app shouldn't vanish over one bad frame.
            Log.Info($"unhandled: {e.Exception}");
            e.Handled = true;
        };
        AppDomain.CurrentDomain.UnhandledException += (_, e) => Log.Info($"fatal: {e.ExceptionObject}");
        app.Startup += (_, _) => Start(app);
        app.Run();
        instance.ReleaseMutex();
        return 0;
    }

    private static void ConfigureLogging()
    {
        var logDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Vinyl");
        var logFile = Path.Combine(logDir, "vinyl.log");
        try
        {
            Directory.CreateDirectory(logDir);
            if (File.Exists(logFile) && new FileInfo(logFile).Length > 1_000_000) File.Delete(logFile);
        }
        catch { }
        var gate = new object();
        Log.Sink = line =>
        {
            System.Diagnostics.Debug.WriteLine(line);
            lock (gate)
            {
                try { File.AppendAllText(logFile, line + Environment.NewLine); } catch { }
            }
        };
    }

    private static void Start(Application app)
    {
        var dispatcher = Dispatcher.CurrentDispatcher;
        var settings = Settings.Shared;
        var system = new SystemMonitor();

        var sessions = new MediaSessions();
        var nowPlaying = new NowPlayingService(sessions.Bridges, a => dispatcher.BeginInvoke(a), new ArtworkCache());
        nowPlaying.Start();
        _ = sessions.StartAsync();

        var desktop = new DesktopHost(settings, nowPlaying, system);
        var panel = new MenuPanel(settings, nowPlaying, () => CalibrationWindow.ShowFor(settings.Scene, nowPlaying));
        var tray = new TrayIcon(panel);

        // Debug: open the calibration window at launch.
        if (Environment.GetEnvironmentVariable("VINYL_CALIBRATE") != null)
            CalibrationWindow.ShowFor(settings.Scene, nowPlaying);

        // Debug: show the menu panel in a normal window (for screenshots).
        if (Environment.GetEnvironmentVariable("VINYL_PREVIEW_MENU") != null)
            new MenuPanel(settings, nowPlaying, () => CalibrationWindow.ShowFor(settings.Scene, nowPlaying), preview: true).Show();

        app.Exit += (_, _) =>
        {
            tray.Dispose();
            system.Dispose();
            GC.KeepAlive(desktop);
        };
        Log.Info($"started (scene {settings.Scene.RawValue()})");
    }
}
