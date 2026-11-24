using SkiaSharp;
using Vinyl.Core;
using Xunit;

namespace Vinyl.Core.Tests;

/// Isolates SceneAssets from the developer's own %APPDATA% scene files.
public sealed class IsolatedAssets : IDisposable
{
    public readonly string UserRoot = Path.Combine(Path.GetTempPath(), "vinyl-tests-" + Guid.NewGuid().ToString("N"));
    public IsolatedAssets()
    {
        SceneAssets.UserRoot = UserRoot;
        SceneAssets.BundleRoot = Path.Combine(AppContext.BaseDirectory, "Assets");
    }
    public void Dispose()
    {
        try { Directory.Delete(UserRoot, true); } catch { }
    }
}

public class NoiseTests
{
    // Reference values from the Mac app's Swift implementation (Noise / SplitMix).
    [Theory]
    [InlineData(0, 0, 0f)]
    [InlineData(1, 2, 0.0699367002f)]
    [InlineData(-5, 17, 0.519271076f)]
    [InlineData(123456, -98765, 0.0974290445f)]
    [InlineData(2147483, 7, 0.216912642f)]
    public void HashMatchesSwift(int x, int y, float expected) => Assert.Equal(expected, Noise.Hash(x, y), 6);

    [Theory]
    [InlineData(0.5f, 0.25f, 0.16058135f)]
    [InlineData(12.3f, -4.7f, 0.292314261f)]
    [InlineData(1000.125f, 33.75f, 0.386157304f)]
    public void ValueMatchesSwift(float x, float y, float expected) => Assert.Equal(expected, Noise.Value(x, y), 5);

    [Fact]
    public void SplitMixMatchesSwift()
    {
        var r = new SplitMix(11);
        Assert.Equal(5833679380957638813UL, r.NextUInt());
        Assert.Equal(4839782808629744545UL, r.NextUInt());
        Assert.Equal(70.2567f, r.Next(-150, 150), 3);
    }
}

[Collection("assets")]
public class SceneConfigTests : IClassFixture<IsolatedAssets>
{
    [Fact]
    public void BundledScenesDecode()
    {
        var tt = SceneConfig.Load(SceneID.Turntable);
        Assert.Equal(0.5349, tt.Record.Center[0], 4);
        Assert.Equal(0.3148, tt.Record.RadiusY, 4);
        Assert.False(tt.PausesInLowPower);
        Assert.Null(tt.Stack);

        var ah = SceneConfig.Load(SceneID.AfterHours);
        Assert.Equal(4, ah.Stack!.Length);
        Assert.Equal("#FFC890", ah.Tint!.Color);
        Assert.Equal(0.45, ah.Sleeve!.Gloss);
        Assert.True(ah.PausesInLowPower);

        var lr = SceneConfig.Load(SceneID.ListeningRoom);
        Assert.Equal(0.18, lr.Sleeve!.Falloff);
        Assert.Equal(0.18, lr.Vignette);
    }

    [Fact]
    public void SaveRoundTripsRounded()
    {
        var c = SceneConfig.Load(SceneID.Turntable);
        c.Record.Center = new[] { 0.123456789, 0.5 };
        SceneAssets.Save(c, SceneID.Turntable);
        Assert.True(SceneAssets.HasUserGeometry(SceneID.Turntable));
        var back = SceneConfig.Load(SceneID.Turntable);
        Assert.Equal(0.1235, back.Record.Center[0]);
        var json = File.ReadAllText(Path.Combine(SceneAssets.UserDir(SceneID.Turntable), "scene.json"));
        Assert.DoesNotContain("\"stack\"", json);          // nil fields are omitted, like the Mac encoder
        SceneAssets.ResetGeometry(SceneID.Turntable);
        Assert.False(SceneAssets.HasUserGeometry(SceneID.Turntable));
    }

    [Fact]
    public void TintMixesTowardWhite()
    {
        var t = new TintConfig { Color = "#FFC890", Amount = 0.25 };
        var c = t.MultiplyColor()!.Value;
        Assert.Equal(255, c.Red);
        Assert.Equal((byte)Math.Round((0.75 + 0.25 * 0xC8 / 255.0) * 255), c.Green);
        Assert.Null(new TintConfig { Color = "#FFC890", Amount = 0 }.MultiplyColor());
    }
}

public class GeometryTests
{
    [Fact]
    public void HomographyMapsCorners()
    {
        var q = new[] { new SKPoint(225, 395), new SKPoint(622, 376), new SKPoint(634, 728), new SKPoint(244, 748) };
        var m = Homography.Map(1000, 1000, q);
        var corners = new[] { new SKPoint(0, 0), new SKPoint(1000, 0), new SKPoint(1000, 1000), new SKPoint(0, 1000) };
        for (int i = 0; i < 4; i++)
        {
            var p = m.MapPoint(corners[i]);
            Assert.Equal(q[i].X, p.X, 2);
            Assert.Equal(q[i].Y, p.Y, 2);
        }
    }

    [Fact]
    public void FitKeepsFocalPointAndCoversView()
    {
        var space = new PlateSpace(16.0 / 9.0);
        // A 16:10 screen: plate is scaled to the height and cropped left/right around the focal point.
        var (s, ox, oy) = SceneBaker.Fit(space, new[] { 0.55, 0.5 }, 1440, 900);
        Assert.Equal(900.0 / 1080, s, 6);
        Assert.Equal(0, oy, 6);
        Assert.True(ox <= 0 && ox >= 1440 - 1920 * s);
        Assert.Equal(720 - 0.55 * 1920 * s, ox, 6);
    }
}

public class SpinTests
{
    private sealed class FakeOutput : ISpinOutput
    {
        public double Now { get; set; }
        public double Angle;
        public bool Steady, Ticking;
        public void SetAngle(double a) => Angle = a;
        public void StartSteady(double a, double omega) { Steady = true; Angle = a; }
        public void StopSteady() => Steady = false;
        public void StartTicks() => Ticking = true;
        public void StopTicks() => Ticking = false;
    }

    [Fact]
    public void RampsUpThenHandsOffToSteady()
    {
        var o = new FakeOutput();
        var m = new SpinMotion(o);
        m.SetSpinning(true);
        Assert.True(o.Ticking);
        Assert.False(o.Steady);
        for (int i = 0; i < 60; i++) { o.Now += 1 / 60.0; m.Tick(); }
        Assert.False(o.Ticking);
        Assert.True(o.Steady);
        Assert.True(o.Angle < 0, "records turn clockwise");
    }

    [Fact]
    public void CoastsDownAndSuspends()
    {
        var o = new FakeOutput();
        var m = new SpinMotion(o);
        m.SetSpinning(true, animated: false);
        Assert.True(o.Steady);
        o.Now = 1;
        m.SetSpinning(false);
        Assert.False(o.Steady);
        Assert.True(o.Ticking);
        for (int i = 0; i < 90; i++) { o.Now += 1 / 60.0; m.Tick(); }
        Assert.False(o.Ticking);
        Assert.False(o.Steady);

        m.SetSpinning(true, animated: false);
        m.SetSuspended(true);
        Assert.False(o.Steady);
        m.SetSuspended(false);
        Assert.True(o.Steady);
    }
}

public class NowPlayingTests
{
    private sealed class FakeBridge : IPlayerBridge
    {
        public FakeBridge(PlayerSource s) { Source = s; }
        public PlayerSource Source { get; }
        public event Action<PlayerSnapshot>? Snapshot;
        public void Send(PlayerSnapshot s) => Snapshot?.Invoke(s);
        public void Start() { }
        public Task<double?> PollPosition() => Task.FromResult<double?>(null);
        public Task<Artwork?> LoadArtwork(TrackInfo track, object? hint) => Task.FromResult<Artwork?>(null);
    }

    private static NowPlayingService Make(out FakeBridge spotify, out FakeBridge music)
    {
        spotify = new FakeBridge(PlayerSource.Spotify);
        music = new FakeBridge(PlayerSource.Music);
        var gate = new object();
        // Serialised like the UI thread: artwork loads finish on the thread pool.
        var svc = new NowPlayingService(new IPlayerBridge[] { spotify, music }, a => { lock (gate) a(); },
            new ArtworkCache(Path.Combine(Path.GetTempPath(), "vinyl-art-" + Guid.NewGuid().ToString("N"))));
        svc.Start();
        return svc;
    }

    [Fact]
    public void MostRecentlyStartedPlayerWins()
    {
        var svc = Make(out var spotify, out var music);
        spotify.Send(new PlayerSnapshot(PlayState.Playing, new TrackInfo("A", "X", "Album A", 200), 10));
        Assert.Equal(PlayerSource.Spotify, svc.State.Source);
        Thread.Sleep(5);
        music.Send(new PlayerSnapshot(PlayState.Playing, new TrackInfo("B", "Y", "Album B", 180), 0));
        Assert.Equal(PlayerSource.Music, svc.State.Source);
        Assert.True(svc.State.IsPlaying);
        music.Send(PlayerSnapshot.Stopped);
        Assert.Equal(PlayerSource.Spotify, svc.State.Source);
        spotify.Send(PlayerSnapshot.Stopped);
        Assert.Null(svc.State.Source);
    }

    [Fact]
    public void PausedKeepsPositionAndDuration()
    {
        var svc = Make(out var spotify, out _);
        spotify.Send(new PlayerSnapshot(PlayState.Playing, new TrackInfo("A", "X", "Album", 200), 42));
        spotify.Send(new PlayerSnapshot(PlayState.Paused, new TrackInfo("A", "X", "Album", 0)));
        Assert.False(svc.State.IsPlaying);
        Assert.Equal(200, svc.State.Duration);
        Assert.InRange(svc.State.Position, 42, 43);
        Assert.Equal("A", svc.State.Title);
    }

    [Fact]
    public void ArtworkKeyGroupsAlbums()
    {
        Assert.Equal("X|Album", new TrackInfo("A", "X", "Album", 1).ArtworkKey);
        Assert.Equal("X|A", new TrackInfo("A", "X", "", 1).ArtworkKey);
    }
}

[Collection("assets")]
public class PlateTests : IClassFixture<IsolatedAssets>
{
    /// Sizes of the Mac app's VINYL_DUMP_PLATES output.
    [Theory]
    [InlineData(SceneID.Turntable, 2560, 1440, 2124, 2004)]
    [InlineData(SceneID.ListeningRoom, 3840, 2160, 1360, 660)]
    [InlineData(SceneID.AfterHours, 3840, 2160, 1360, 660)]
    public void PlateSizesMatchMac(SceneID id, int bgW, int bgH, int plinthW, int plinthH)
    {
        PlaceholderPlates.Invalidate();
        var p = PlaceholderPlates.Plates(id, SceneConfig.Load(id));
        Assert.Equal(bgW, p.Background.Width);
        Assert.Equal(bgH, p.Background.Height);
        Assert.Equal(plinthW, p.Plinth!.Image.Width);
        Assert.Equal(plinthH, p.Plinth.Image.Height);
        PlaceholderPlates.Invalidate();
    }

    [Fact]
    public void FramesRenderForEveryScene()
    {
        var dir = Path.Combine(Path.GetTempPath(), "vinyl-frames-" + Guid.NewGuid().ToString("N"));
        PlateDump.Frames(dir, 960, 540);
        foreach (var id in SceneIDs.All)
        {
            using var img = SKImage.FromEncodedData(Path.Combine(dir, $"{id.RawValue()}-frame.png"));
            Assert.Equal(960, img.Width);
            using var bmp = SKBitmap.FromImage(img);
            // Not blank: the centre of the frame isn't black.
            var c = bmp.GetPixel(480, 270);
            Assert.True(c.Red + c.Green + c.Blue > 0);
        }
        Directory.Delete(dir, true);
    }
}
