using System;
using Microsoft.Win32;
using Drawing = System.Drawing;
using Forms = System.Windows.Forms;

namespace Vinyl.Windows;

/// The notification-area icon (the Mac app's menu bar item). Left or right click opens the panel.
internal sealed class TrayIcon : IDisposable
{
    private readonly Forms.NotifyIcon icon;
    private readonly MenuPanel panel;
    private IntPtr hicon;

    public TrayIcon(MenuPanel panel)
    {
        this.panel = panel;
        icon = new Forms.NotifyIcon { Text = "Vinyl", Visible = false };
        UpdateIcon();
        icon.Visible = true;
        icon.MouseUp += (_, e) =>
        {
            if (e.Button is Forms.MouseButtons.Left or Forms.MouseButtons.Right) Toggle();
        };
        SystemEvents.UserPreferenceChanged += OnPreferences;
    }

    private void OnPreferences(object? sender, UserPreferenceChangedEventArgs e)
    {
        if (e.Category is UserPreferenceCategory.General or UserPreferenceCategory.Color or UserPreferenceCategory.VisualStyle)
            panel.Dispatcher.BeginInvoke(UpdateIcon);
    }

    private void Toggle()
    {
        if (panel.IsVisible) { panel.Hide(); return; }
        // This click is what just closed the panel (it lost focus to the taskbar).
        if ((DateTime.UtcNow - panel.LastDeactivated).TotalMilliseconds < 350) return;
        panel.ShowNearCursor();
    }

    /// "record.circle": a ring with a filled centre, white on a dark taskbar, black on a light one.
    private void UpdateIcon()
    {
        bool lightTaskbar = false;
        try
        {
            using var k = Registry.CurrentUser.OpenSubKey(@"Software\Microsoft\Windows\CurrentVersion\Themes\Personalize");
            lightTaskbar = k?.GetValue("SystemUsesLightTheme") is int v && v != 0;
        }
        catch { }
        int size = Math.Max(16, Forms.SystemInformation.SmallIconSize.Width) * 2;
        using var bmp = new Drawing.Bitmap(size, size);
        using (var g = Drawing.Graphics.FromImage(bmp))
        {
            g.SmoothingMode = Drawing.Drawing2D.SmoothingMode.AntiAlias;
            g.Clear(Drawing.Color.Transparent);
            var color = lightTaskbar ? Drawing.Color.FromArgb(255, 25, 25, 25) : Drawing.Color.White;
            float s = size / 16f;
            using var pen = new Drawing.Pen(color, 1.35f * s);
            g.DrawEllipse(pen, 1.6f * s, 1.6f * s, 12.8f * s, 12.8f * s);
            using var brush = new Drawing.SolidBrush(color);
            g.FillEllipse(brush, 5.1f * s, 5.1f * s, 5.8f * s, 5.8f * s);
        }
        var old = hicon;
        hicon = bmp.GetHicon();
        var oldIcon = icon.Icon;
        icon.Icon = Drawing.Icon.FromHandle(hicon);
        oldIcon?.Dispose();
        if (old != IntPtr.Zero) Native.DestroyIcon(old);
    }

    public void Dispose()
    {
        SystemEvents.UserPreferenceChanged -= OnPreferences;
        icon.Visible = false;
        icon.Dispose();
        if (hicon != IntPtr.Zero) Native.DestroyIcon(hicon);
    }
}
