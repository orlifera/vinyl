using System;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Vinyl.Core;

namespace Vinyl.Windows;

/// The user's own wallpaper, per monitor. With "Hide background" the Mac app makes its window
/// transparent; a window under the desktop icons can't reliably be transparent on Windows, so
/// Vinyl paints the wallpaper behind the turntable instead (same picture, same placement).
internal static class Wallpaper
{
    private enum Position { Center = 0, Tile = 1, Stretch = 2, Fit = 3, Fill = 4, Span = 5 }

    [ComImport, Guid("B92B56A9-8B55-4E14-9A89-0199BBB6F93B"), InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IDesktopWallpaper
    {
        void SetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string? monitorID, [MarshalAs(UnmanagedType.LPWStr)] string wallpaper);
        [return: MarshalAs(UnmanagedType.LPWStr)] string GetWallpaper([MarshalAs(UnmanagedType.LPWStr)] string? monitorID);
        [return: MarshalAs(UnmanagedType.LPWStr)] string GetMonitorDevicePathAt(uint monitorIndex);
        uint GetMonitorDevicePathCount();
        Native.RECT GetMonitorRECT([MarshalAs(UnmanagedType.LPWStr)] string monitorID);
        void SetBackgroundColor(uint color);
        uint GetBackgroundColor();
        void SetPosition(Position position);
        Position GetPosition();
    }

    [ComImport, Guid("C2CF3110-460E-4fc1-B9D0-8A1C0C9CC4BD")]
    private class DesktopWallpaperClass { }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool SystemParametersInfo(uint action, uint param, System.Text.StringBuilder value, uint winIni);

    /// Desktop background colour and wallpaper brush for the monitor whose bounds (physical
    /// pixels) are `bounds`.
    public static (Color color, Brush? image) For(Native.RECT bounds, double screenPixelWidth)
    {
        string? path = null;
        var position = Position.Fill;
        uint bg = 0;
        try
        {
            var dw = (IDesktopWallpaper)new DesktopWallpaperClass();
            position = dw.GetPosition();
            bg = dw.GetBackgroundColor();
            uint n = dw.GetMonitorDevicePathCount();
            for (uint i = 0; i < n; i++)
            {
                var id = dw.GetMonitorDevicePathAt(i);
                var r = dw.GetMonitorRECT(id);
                if (r.Left == bounds.Left && r.Top == bounds.Top && r.Right == bounds.Right && r.Bottom == bounds.Bottom)
                {
                    path = dw.GetWallpaper(id);
                    break;
                }
            }
            if (string.IsNullOrEmpty(path)) path = dw.GetWallpaper(null);
            Marshal.ReleaseComObject(dw);
        }
        catch (Exception e)
        {
            Log.Info($"IDesktopWallpaper failed: {e.Message}");
        }
        if (string.IsNullOrEmpty(path))
        {
            var sb = new System.Text.StringBuilder(520);
            if (SystemParametersInfo(0x0073 /* SPI_GETDESKWALLPAPER */, (uint)sb.Capacity, sb, 0)) path = sb.ToString();
        }

        var color = Color.FromRgb((byte)(bg & 0xFF), (byte)((bg >> 8) & 0xFF), (byte)((bg >> 16) & 0xFF));
        if (string.IsNullOrEmpty(path) || !File.Exists(path)) return (color, null);
        try
        {
            var img = new BitmapImage();
            img.BeginInit();
            img.UriSource = new Uri(path);
            img.CacheOption = BitmapCacheOption.OnLoad;
            img.DecodePixelWidth = (int)Math.Max(1920, screenPixelWidth);
            img.EndInit();
            img.Freeze();
            var brush = new ImageBrush(img) { AlignmentX = AlignmentX.Center, AlignmentY = AlignmentY.Center };
            switch (position)
            {
                case Position.Center: brush.Stretch = Stretch.None; break;
                case Position.Stretch: brush.Stretch = Stretch.Fill; break;
                case Position.Fit: brush.Stretch = Stretch.Uniform; break;
                case Position.Tile:
                    brush.Stretch = Stretch.None;
                    brush.TileMode = TileMode.Tile;
                    brush.ViewportUnits = BrushMappingMode.Absolute;
                    brush.Viewport = new Rect(0, 0, img.PixelWidth, img.PixelHeight);
                    break;
                default: brush.Stretch = Stretch.UniformToFill; break;
            }
            brush.Freeze();
            return (color, brush);
        }
        catch (Exception e)
        {
            Log.Info($"couldn't load wallpaper {path}: {e.Message}");
            return (color, null);
        }
    }
}
