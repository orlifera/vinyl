using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows.Interop;
using System.Windows.Threading;
using Microsoft.Win32;
using Vinyl.Core;
using global::Windows.System.Power;

namespace Vinyl.Windows;

/// System-wide reasons nothing is visible (screens off, asleep, locked, session switched away),
/// plus Energy Saver, explorer restarts and display changes. Raises everything on the UI thread.
internal sealed class SystemMonitor : IDisposable
{
    public bool ScreensAsleep { get; private set; }
    public bool ScreenLocked { get; private set; }
    public bool SessionInactive { get; private set; }
    public bool SystemPaused => ScreensAsleep || ScreenLocked || SessionInactive;

    /// Sleep/lock/display state changed.
    public event Action? PauseChanged;
    /// Monitors were added/removed/rearranged, or explorer restarted (the desktop windows are gone).
    public event Action? DesktopChanged;
    /// Something may have covered or uncovered the desktop (debounced).
    public event Action? WindowsChanged;
    /// Wallpaper or theme changed.
    public event Action? AppearanceChanged;

    private readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    private readonly HwndSource messages;
    private readonly uint taskbarCreated;
    private IntPtr displayNotification;
    private readonly List<IntPtr> hooks = new();
    private readonly Native.WinEventProc hookProc;    // kept alive for the hooks
    private readonly DispatcherTimer windowsDebounce;
    private readonly DispatcherTimer desktopDebounce;

    public SystemMonitor()
    {
        // A hidden top-level window (message-only windows don't get broadcasts like TaskbarCreated).
        messages = new HwndSource(new HwndSourceParameters("VinylMessages") { Width = 0, Height = 0, WindowStyle = 0 });
        messages.AddHook(WndProc);
        taskbarCreated = Native.RegisterWindowMessage("TaskbarCreated");
        displayNotification = Native.RegisterPowerSettingNotification(messages.Handle, ref Native.GUID_CONSOLE_DISPLAY_STATE, 0);

        SystemEvents.PowerModeChanged += OnPowerModeChanged;
        SystemEvents.SessionSwitch += OnSessionSwitch;
        SystemEvents.DisplaySettingsChanged += OnDisplaySettingsChanged;
        SystemEvents.UserPreferenceChanged += OnUserPreferenceChanged;

        windowsDebounce = new DispatcherTimer(TimeSpan.FromMilliseconds(250), DispatcherPriority.Background, (_, _) =>
        {
            windowsDebounce!.Stop();
            WindowsChanged?.Invoke();
        }, dispatcher) { IsEnabled = false };
        desktopDebounce = new DispatcherTimer(TimeSpan.FromMilliseconds(300), DispatcherPriority.Normal, (_, _) =>
        {
            desktopDebounce!.Stop();
            DesktopChanged?.Invoke();
        }, dispatcher) { IsEnabled = false };

        hookProc = OnWinEvent;
        uint flags = Native.WINEVENT_OUTOFCONTEXT | Native.WINEVENT_SKIPOWNPROCESS;
        foreach (var (min, max) in new[]
        {
            (Native.EVENT_SYSTEM_FOREGROUND, Native.EVENT_SYSTEM_FOREGROUND),
            (Native.EVENT_SYSTEM_MOVESIZEEND, Native.EVENT_SYSTEM_MOVESIZEEND),
            (Native.EVENT_SYSTEM_MINIMIZESTART, Native.EVENT_SYSTEM_MINIMIZEEND),
            (Native.EVENT_SYSTEM_DESKTOPSWITCH, Native.EVENT_SYSTEM_DESKTOPSWITCH),
            (Native.EVENT_OBJECT_DESTROY, Native.EVENT_OBJECT_HIDE),
            (Native.EVENT_OBJECT_LOCATIONCHANGE, Native.EVENT_OBJECT_LOCATIONCHANGE),
            (Native.EVENT_OBJECT_CLOAKED, Native.EVENT_OBJECT_UNCLOAKED),
        })
        {
            var h = Native.SetWinEventHook(min, max, IntPtr.Zero, hookProc, 0, 0, flags);
            if (h != IntPtr.Zero) hooks.Add(h);
        }

        try
        {
            PowerManager.EnergySaverStatusChanged += (_, _) => dispatcher.BeginInvoke(UpdateEnergySaver);
        }
        catch (Exception e) { Log.Info($"energy saver status unavailable: {e.Message}"); }
        UpdateEnergySaver();
    }

    private void UpdateEnergySaver()
    {
        bool on = Environment.GetEnvironmentVariable("VINYL_SIMULATE_LOW_POWER") != null;
        try { on |= PowerManager.EnergySaverStatus == EnergySaverStatus.On; } catch { }
        Settings.Shared.IsLowPowerMode = on;
    }

    private void OnWinEvent(IntPtr hook, uint evt, IntPtr hwnd, int idObject, int idChild, uint thread, uint time)
    {
        // Only whole top-level windows matter (not carets, cursors, scrollbars…).
        if (idObject != Native.OBJID_WINDOW || idChild != 0) return;
        if (evt == Native.EVENT_OBJECT_LOCATIONCHANGE || evt is >= Native.EVENT_OBJECT_DESTROY and <= Native.EVENT_OBJECT_HIDE)
        {
            if (hwnd == IntPtr.Zero || Native.GetAncestorRoot(hwnd) != hwnd) return;
        }
        if (!windowsDebounce.IsEnabled) windowsDebounce.Start();
    }

    private void Set(Action apply, string what)
    {
        dispatcher.BeginInvoke(() =>
        {
            apply();
            Log.Trace($"system: {what}");
            PauseChanged?.Invoke();
        });
    }

    private void OnPowerModeChanged(object? sender, PowerModeChangedEventArgs e)
    {
        if (e.Mode == PowerModes.Suspend) Set(() => ScreensAsleep = true, "suspend");
        else if (e.Mode == PowerModes.Resume) Set(() => ScreensAsleep = false, "resume");
    }

    private void OnSessionSwitch(object? sender, SessionSwitchEventArgs e)
    {
        switch (e.Reason)
        {
            case SessionSwitchReason.SessionLock: Set(() => ScreenLocked = true, "locked"); break;
            case SessionSwitchReason.SessionUnlock: Set(() => ScreenLocked = false, "unlocked"); break;
            case SessionSwitchReason.ConsoleDisconnect:
            case SessionSwitchReason.RemoteDisconnect: Set(() => SessionInactive = true, "session inactive"); break;
            case SessionSwitchReason.ConsoleConnect:
            case SessionSwitchReason.RemoteConnect: Set(() => SessionInactive = false, "session active"); break;
        }
    }

    private void OnDisplaySettingsChanged(object? sender, EventArgs e) =>
        dispatcher.BeginInvoke(() => { desktopDebounce.Stop(); desktopDebounce.Start(); });

    private void OnUserPreferenceChanged(object? sender, UserPreferenceChangedEventArgs e)
    {
        if (e.Category is UserPreferenceCategory.Desktop or UserPreferenceCategory.General or UserPreferenceCategory.Color)
            dispatcher.BeginInvoke(() => AppearanceChanged?.Invoke());
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (msg == Native.WM_POWERBROADCAST && wParam.ToInt32() == Native.PBT_POWERSETTINGCHANGE && lParam != IntPtr.Zero)
        {
            var setting = Marshal.PtrToStructure<Native.POWERBROADCAST_SETTING>(lParam);
            if (setting.PowerSetting == Native.GUID_CONSOLE_DISPLAY_STATE)
            {
                bool off = setting.Data == 0;     // 0 off, 1 on, 2 dimmed
                if (off != ScreensAsleep) Set(() => ScreensAsleep = off, off ? "displays off" : "displays on");
            }
        }
        else if (msg == (int)taskbarCreated)
        {
            Log.Info("explorer restarted; re-attaching desktop windows");
            desktopDebounce.Stop();
            desktopDebounce.Start();
        }
        return IntPtr.Zero;
    }

    /// Approximates macOS window occlusion: is the monitor covered by a fullscreen or maximised
    /// window (on the current virtual desktop)?
    public static bool IsCovered(Native.RECT monitor, IntPtr monitorHandle)
    {
        bool covered = false;
        uint ownPid = (uint)Environment.ProcessId;
        Native.EnumWindows((hwnd, _) =>
        {
            if (!Native.IsWindowVisible(hwnd) || Native.IsIconic(hwnd) || Native.IsCloaked(hwnd)) return true;
            Native.GetWindowThreadProcessId(hwnd, out uint pid);
            if (pid == ownPid) return true;
            long ex = Native.GetWindowLongPtr(hwnd, Native.GWL_EXSTYLE).ToInt64();
            if ((ex & Native.WS_EX_TOOLWINDOW) != 0) return true;
            var cls = Native.ClassName(hwnd);
            if (cls is "Progman" or "WorkerW" or "Shell_TrayWnd" or "Shell_SecondaryTrayWnd"
                or "Windows.UI.Core.CoreWindow" or "XamlExplorerHostIslandWindow") return true;
            if (Native.MonitorFromWindow(hwnd, Native.MONITOR_DEFAULTTONULL) != monitorHandle) return true;
            if (Native.IsZoomed(hwnd)) { covered = true; return false; }
            Native.GetWindowRect(hwnd, out var r);
            if (r.Left <= monitor.Left && r.Top <= monitor.Top && r.Right >= monitor.Right && r.Bottom >= monitor.Bottom)
            {
                covered = true;
                return false;
            }
            return true;
        }, IntPtr.Zero);
        return covered;
    }

    public void Dispose()
    {
        foreach (var h in hooks) Native.UnhookWinEvent(h);
        hooks.Clear();
        if (displayNotification != IntPtr.Zero) Native.UnregisterPowerSettingNotification(displayNotification);
        displayNotification = IntPtr.Zero;
        SystemEvents.PowerModeChanged -= OnPowerModeChanged;
        SystemEvents.SessionSwitch -= OnSessionSwitch;
        SystemEvents.DisplaySettingsChanged -= OnDisplaySettingsChanged;
        SystemEvents.UserPreferenceChanged -= OnUserPreferenceChanged;
        messages.Dispose();
    }
}
