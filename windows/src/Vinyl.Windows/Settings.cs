using System;
using System.IO;
using System.Text.Json;
using Microsoft.Win32;
using Vinyl.Core;

namespace Vinyl.Windows;

/// Which screens get a scene window.
public enum DisplayMode { All, Main }

public static class DisplayModes
{
    public static readonly DisplayMode[] All = { DisplayMode.All, DisplayMode.Main };
    public static string DisplayName(this DisplayMode m) => m == DisplayMode.All ? "All displays" : "Main display only";
}

/// App-wide user settings, persisted in %APPDATA%\Vinyl\settings.json.
public sealed class Settings
{
    public static readonly Settings Shared = new();

    /// Raised with the property name after any change.
    public event Action<string>? Changed;

    private SceneID scene;
    private bool hideBackground;
    private DisplayMode displayMode;
    private bool pauseInLowPower;
    private bool isLowPowerMode;

    public SceneID Scene { get => scene; set => Set(ref scene, value, nameof(Scene)); }
    /// Only the turntable and sleeve, over the user's own wallpaper.
    public bool HideBackground { get => hideBackground; set => Set(ref hideBackground, value, nameof(HideBackground)); }
    public DisplayMode DisplayMode { get => displayMode; set => Set(ref displayMode, value, nameof(DisplayMode)); }
    /// Listening Room / After Hours stop spinning while Windows Energy Saver is on.
    public bool PauseInLowPower { get => pauseInLowPower; set => Set(ref pauseInLowPower, value, nameof(PauseInLowPower)); }
    /// Mirrors Windows Energy Saver (battery saver). Set by SystemMonitor.
    public bool IsLowPowerMode { get => isLowPowerMode; internal set => Set(ref isLowPowerMode, value, nameof(IsLowPowerMode), persist: false); }

    private static string FilePath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Vinyl", "settings.json");

    private sealed class Stored
    {
        public string? Scene { get; set; }
        public bool? HideBackground { get; set; }
        public string? DisplayMode { get; set; }
        public bool? PauseInLowPower { get; set; }
    }

    private Settings()
    {
        Stored s = new();
        try
        {
            if (File.Exists(FilePath)) s = JsonSerializer.Deserialize<Stored>(File.ReadAllText(FilePath)) ?? new Stored();
        }
        catch (Exception e) { Log.Info($"couldn't read settings: {e.Message}"); }
        var saved = SceneIDs.FromRaw(s.Scene) ?? SceneID.Turntable;
        scene = saved.IsAvailable() ? saved : SceneID.Turntable;
        hideBackground = s.HideBackground ?? false;
        displayMode = s.DisplayMode == "main" ? DisplayMode.Main : DisplayMode.All;
        pauseInLowPower = s.PauseInLowPower ?? true;
        isLowPowerMode = Environment.GetEnvironmentVariable("VINYL_SIMULATE_LOW_POWER") != null;
    }

    private void Set<T>(ref T field, T value, string name, bool persist = true)
    {
        if (Equals(field, value)) return;
        field = value;
        if (persist) Save();
        Changed?.Invoke(name);
    }

    private void Save()
    {
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
            var json = JsonSerializer.Serialize(new Stored
            {
                Scene = scene.RawValue(),
                HideBackground = hideBackground,
                DisplayMode = displayMode == DisplayMode.Main ? "main" : "all",
                PauseInLowPower = pauseInLowPower,
            }, new JsonSerializerOptions { WriteIndented = true });
            File.WriteAllText(FilePath, json);
        }
        catch (Exception e) { Log.Info($"couldn't save settings: {e.Message}"); }
    }

    // MARK: Launch at login (the registry is the source of truth, not settings.json)

    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ApprovedKey = @"Software\Microsoft\Windows\CurrentVersion\Explorer\StartupApproved\Run";
    private const string ValueName = "Vinyl";

    private static string ExePath => Environment.ProcessPath ?? Path.Combine(AppContext.BaseDirectory, "Vinyl.exe");

    public bool LaunchAtLogin => IsRegistered && !IsDisabledInSettings;

    /// Registered, but turned off in Settings → Apps → Startup (the counterpart of macOS
    /// "requires approval").
    public bool LoginItemNeedsApproval => IsRegistered && IsDisabledInSettings;

    private static bool IsRegistered
    {
        get
        {
            using var k = Registry.CurrentUser.OpenSubKey(RunKey);
            return k?.GetValue(ValueName) is string v && v.Contains(ExePath, StringComparison.OrdinalIgnoreCase);
        }
    }

    /// StartupApproved\Run stores 12 bytes; an odd first byte means disabled.
    private static bool IsDisabledInSettings
    {
        get
        {
            using var k = Registry.CurrentUser.OpenSubKey(ApprovedKey);
            return k?.GetValue(ValueName) is byte[] b && b.Length > 0 && (b[0] & 1) == 1;
        }
    }

    public void SetLaunchAtLogin(bool on)
    {
        try
        {
            using var k = Registry.CurrentUser.CreateSubKey(RunKey);
            if (on) k.SetValue(ValueName, $"\"{ExePath}\"");
            else k.DeleteValue(ValueName, throwOnMissingValue: false);
        }
        catch (Exception e)
        {
            Log.Info($"launch at login {(on ? "register" : "unregister")} failed: {e.Message}");
        }
        Changed?.Invoke(nameof(LaunchAtLogin));
        if (on && LoginItemNeedsApproval) OpenStartupSettings();
    }

    public static void OpenStartupSettings()
    {
        try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("ms-settings:startupapps") { UseShellExecute = true }); }
        catch { }
    }
}
