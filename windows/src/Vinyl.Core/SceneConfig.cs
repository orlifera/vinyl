using System.Text.Json;
using System.Text.Json.Serialization;
using SkiaSharp;

namespace Vinyl.Core;

public enum SceneID { ListeningRoom, AfterHours, Turntable }

public static class SceneIDs
{
    public static readonly SceneID[] All = { SceneID.ListeningRoom, SceneID.AfterHours, SceneID.Turntable };

    public static string RawValue(this SceneID id) => id switch
    {
        SceneID.ListeningRoom => "listening-room",
        SceneID.AfterHours => "after-hours",
        _ => "turntable",
    };

    public static SceneID? FromRaw(string? raw) => raw switch
    {
        "listening-room" => SceneID.ListeningRoom,
        "after-hours" => SceneID.AfterHours,
        "turntable" => SceneID.Turntable,
        _ => null,
    };

    public static string DisplayName(this SceneID id) => id switch
    {
        SceneID.ListeningRoom => "Listening Room",
        SceneID.AfterHours => "After Hours",
        _ => "Turntable",
    };

    public static bool IsAvailable(this SceneID id) => true;

    /// Perspective (3/4 front) scenes vs. the overhead Turntable.
    public static bool IsPerspective(this SceneID id) => id != SceneID.Turntable;
}

/// A quad given as four normalized plate points, top-left origin (y down), in order TL, TR, BR, BL.
/// Properties are declared alphabetically so saved JSON has sorted keys (like the Mac app).
public sealed class QuadConfig
{
    [JsonPropertyName("corners")] public double[][] Corners { get; set; } = Array.Empty<double[]>();
    /// Strength of the left-to-right light falloff across the sleeve (0 = none).
    [JsonPropertyName("falloff")] public double? Falloff { get; set; }
    [JsonPropertyName("gloss")] public double? Gloss { get; set; }
    [JsonPropertyName("shadow")] public bool? Shadow { get; set; }

    public QuadConfig Clone() => new()
    {
        Corners = Corners.Select(c => (double[])c.Clone()).ToArray(),
        Falloff = Falloff, Gloss = Gloss, Shadow = Shadow,
    };
}

public sealed class RecordConfig
{
    /// Normalized plate point (y down).
    [JsonPropertyName("center")] public double[] Center { get; set; } = { 0.5, 0.5 };
    [JsonPropertyName("labelRatio")] public double? LabelRatio { get; set; }
    /// Normalized by plate width.
    [JsonPropertyName("radiusX")] public double RadiusX { get; set; }
    /// Normalized by plate height.
    [JsonPropertyName("radiusY")] public double RadiusY { get; set; }
    [JsonPropertyName("tiltDeg")] public double? TiltDeg { get; set; }

    public RecordConfig Clone() => new()
    {
        Center = (double[])Center.Clone(), LabelRatio = LabelRatio, RadiusX = RadiusX, RadiusY = RadiusY, TiltDeg = TiltDeg,
    };
}

public sealed class TintConfig
{
    [JsonPropertyName("amount")] public double Amount { get; set; }
    [JsonPropertyName("color")] public string Color { get; set; } = "#FFFFFF";

    /// mix(white, color, amount): what gets multiplied in. Null when the tint is a no-op.
    public SKColor? MultiplyColor()
    {
        if (Amount <= 0 || !Hex.TryParse(Color, out var c)) return null;
        double a = Math.Min(1, Amount);
        byte Mix(byte v) => (byte)Math.Round((1 - a + a * v / 255.0) * 255);
        return new SKColor(Mix(c.Red), Mix(c.Green), Mix(c.Blue));
    }
}

/// Geometry for the live layers, loaded from Assets/Scenes/&lt;id&gt;/scene.json.
public sealed class SceneConfig
{
    /// Plate width / height. Defaults to 16:9.
    [JsonPropertyName("aspect")] public double? Aspect { get; set; }
    /// Normalized point kept on screen when aspect-filling (y down).
    [JsonPropertyName("focalPoint")] public double[]? FocalPoint { get; set; }
    /// Film grain strength (0–1). Default 0.5.
    [JsonPropertyName("grain")] public double? Grain { get; set; }
    /// How lighting_overlay.png is applied: "multiply" (default for photo plates), "softLight", "screen" or "normal".
    [JsonPropertyName("lightingBlend")] public string? LightingBlend { get; set; }
    [JsonPropertyName("pausesInLowPower")] public bool? PausesInLowPower { get; set; }
    [JsonPropertyName("record")] public RecordConfig Record { get; set; } = new();
    [JsonPropertyName("sleeve")] public QuadConfig? Sleeve { get; set; }
    [JsonPropertyName("stack")] public QuadConfig[]? Stack { get; set; }
    [JsonPropertyName("tint")] public TintConfig? Tint { get; set; }
    /// Screen-space darkening toward the corners (0–1). Default 0.2.
    [JsonPropertyName("vignette")] public double? Vignette { get; set; }

    public SceneConfig Clone() => new()
    {
        Aspect = Aspect,
        FocalPoint = (double[]?)FocalPoint?.Clone(),
        Grain = Grain,
        LightingBlend = LightingBlend,
        PausesInLowPower = PausesInLowPower,
        Record = Record.Clone(),
        Sleeve = Sleeve?.Clone(),
        Stack = Stack?.Select(q => q.Clone()).ToArray(),
        Tint = Tint == null ? null : new TintConfig { Amount = Tint.Amount, Color = Tint.Color },
        Vignette = Vignette,
    };

    internal static readonly JsonSerializerOptions ReadOptions = new()
    {
        PropertyNameCaseInsensitive = true,
        ReadCommentHandling = JsonCommentHandling.Skip,
        AllowTrailingCommas = true,
    };

    internal static readonly JsonSerializerOptions WriteOptions = new()
    {
        WriteIndented = true,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public static SceneConfig Parse(string json) =>
        JsonSerializer.Deserialize<SceneConfig>(json, ReadOptions) ?? throw new JsonException("empty scene.json");

    public string ToJson() => JsonSerializer.Serialize(this, WriteOptions);

    public static SceneConfig Load(SceneID id)
    {
        var path = SceneAssets.Path(id, "scene.json");
        if (path != null)
        {
            try { return Parse(File.ReadAllText(path)); }
            catch (Exception e) { Log.Info($"bad scene.json at {path}: {e.Message}"); }
        }
        return Builtin(id);
    }

    /// Last resort if the bundled scene.json is missing: Turntable geometry.
    public static SceneConfig Builtin(SceneID id) => new()
    {
        Sleeve = new QuadConfig
        {
            Corners = new[] { new[] { 0.0778, 0.2781 }, new[] { 0.4060, 0.1753 }, new[] { 0.4639, 0.7589 }, new[] { 0.1356, 0.8618 } },
            Shadow = true, Gloss = 0,
        },
        Record = new RecordConfig { Center = new[] { 0.5349, 0.5 }, RadiusX = 0.1771, RadiusY = 0.3148, TiltDeg = 0, LabelRatio = 0.33 },
        PausesInLowPower = false,
        FocalPoint = new[] { 0.55, 0.5 },
        Aspect = 16.0 / 9.0,
    };

    /// 4 decimals is ~0.2 px on a 5K plate; keeps scene.json readable.
    public SceneConfig Rounded()
    {
        static double R(double v) => Math.Round(v * 10000, MidpointRounding.AwayFromZero) / 10000;
        static QuadConfig RQ(QuadConfig q) { var c = q.Clone(); c.Corners = c.Corners.Select(p => p.Select(R).ToArray()).ToArray(); return c; }
        var c = Clone();
        c.Sleeve = Sleeve == null ? null : RQ(Sleeve);
        c.Stack = Stack?.Select(RQ).ToArray();
        c.Record.Center = Record.Center.Select(R).ToArray();
        c.Record.RadiusX = R(Record.RadiusX);
        c.Record.RadiusY = R(Record.RadiusY);
        c.FocalPoint = FocalPoint?.Select(R).ToArray();
        return c;
    }
}

/// Plate coordinate space: 1920 wide, y down (the same orientation as scene.json, so no flipping).
public readonly struct PlateSpace
{
    public readonly float Width;
    public readonly float Height;

    public PlateSpace(double aspect)
    {
        Width = 1920;
        Height = (float)Math.Round(1920 / aspect, MidpointRounding.AwayFromZero);
    }

    public SKPoint Point(double[] p) => new((float)(p[0] * Width), (float)(p[1] * Height));

    public SKRect Rect(SKRect normalized) =>
        new(normalized.Left * Width, normalized.Top * Height, normalized.Right * Width, normalized.Bottom * Height);
}

public static class Hex
{
    public static bool TryParse(string hex, out SKColor color)
    {
        color = SKColors.White;
        var s = hex.Trim();
        if (s.StartsWith('#')) s = s[1..];
        if (s.Length != 6 || !uint.TryParse(s, System.Globalization.NumberStyles.HexNumber, null, out var v)) return false;
        color = new SKColor((byte)(v >> 16), (byte)(v >> 8), (byte)v);
        return true;
    }
}

public static class Log
{
    public static readonly bool Tracing = Environment.GetEnvironmentVariable("VINYL_TRACE_SPIN") != null;

    /// Like the Mac app's SpinController.trace: only with VINYL_TRACE_SPIN=1.
    public static void Trace(string s)
    {
        if (Tracing) Write("Vinyl spin: " + s);
    }

    public static void Info(string s) => Write("Vinyl: " + s);

    public static Action<string> Sink { get; set; } = s => System.Diagnostics.Debug.WriteLine(s);

    private static void Write(string s)
    {
        var line = $"{DateTime.Now:HH:mm:ss.fff} {s}";
        Sink(line);
        if (Tracing) Console.Error.WriteLine(line);
    }
}
