using SkiaSharp;

namespace Vinyl.Core;

public enum PlayerSource { Spotify, Music }

public static class PlayerSources
{
    public static readonly PlayerSource[] All = { PlayerSource.Spotify, PlayerSource.Music };
    public static string RawValue(this PlayerSource s) => s == PlayerSource.Spotify ? "spotify" : "music";
    public static string DisplayName(this PlayerSource s) => s == PlayerSource.Spotify ? "Spotify" : "Apple Music";
}

public sealed record TrackInfo(string Title, string Artist, string Album, double Duration)
{
    public string TrackKey => $"{Title}|{Artist}|{Album}";
    /// Tracks from the same album share art.
    public string ArtworkKey => Album.Length == 0 ? $"{Artist}|{Title}" : $"{Artist}|{Album}";
}

public enum PlayState { Playing, Paused, Stopped }

public sealed record PlayerSnapshot(PlayState State, TrackInfo? Track = null, double? Position = null)
{
    /// Bridge-specific artwork hint (carried over while the track doesn't change).
    public object? ArtworkHint { get; init; }

    public static readonly PlayerSnapshot Stopped = new(PlayState.Stopped);
}

/// Encoded album art plus its decoded image.
public sealed class Artwork
{
    public byte[] Data { get; }
    public int PixelWidth { get; }
    public int PixelHeight { get; }
    private readonly Lazy<SKImage?> image;
    public SKImage? Image => image.Value;

    private Artwork(byte[] data, int w, int h)
    {
        Data = data; PixelWidth = w; PixelHeight = h;
        image = new Lazy<SKImage?>(() => SKImage.FromEncodedData(data));
    }

    public static Artwork? FromBytes(byte[]? data)
    {
        if (data == null || data.Length == 0) return null;
        try
        {
            using var codec = SKCodec.Create(new SKMemoryStream(data));
            if (codec == null) return null;
            return new Artwork(data, codec.Info.Width, codec.Info.Height);
        }
        catch { return null; }
    }
}

public interface IPlayerBridge
{
    PlayerSource Source { get; }
    /// May be raised on any thread.
    event Action<PlayerSnapshot>? Snapshot;
    void Start();
    Task<double?> PollPosition();
    Task<Artwork?> LoadArtwork(TrackInfo track, object? hint);
}

public sealed record NowPlayingState
{
    public PlayerSource? Source { get; init; }
    public string Title { get; init; } = "";
    public string Artist { get; init; } = "";
    public string Album { get; init; } = "";
    public Artwork? Artwork { get; init; }
    /// Changes whenever `Artwork` changes; cheap to compare.
    public int ArtworkID { get; init; }
    public double Duration { get; init; }
    public double Position { get; init; }
    public DateTime PositionDate { get; init; } = DateTime.UtcNow;
    public bool IsPlaying { get; init; }

    /// Position extrapolated to `at` (progress keeps moving between polls).
    public double Elapsed(DateTime? at = null)
    {
        var now = at ?? DateTime.UtcNow;
        double p = Position + (IsPlaying ? (now - PositionDate).TotalSeconds : 0);
        return Duration > 0 ? Math.Min(Math.Max(0, p), Duration) : Math.Max(0, p);
    }
}

/// Detects what Spotify or Apple Music is playing. No login, no API keys.
/// All state changes happen on the thread `post` runs on (the UI thread).
public sealed class NowPlayingService
{
    public NowPlayingState State { get; private set; } = new();
    /// Previously shown album covers, most recent first (After Hours' stack).
    public IReadOnlyList<Artwork> History => history;
    public const int HistoryLimit = 4;

    public event Action? StateChanged;
    public event Action? HistoryChanged;

    private readonly List<Artwork> history = new();
    private readonly List<string> historyKeys = new();
    private string? shownArtworkKey;

    private sealed class Entry
    {
        public required PlayerSnapshot Snap;
        public DateTime? PlayingSince;
        public DateTime Updated;
        public DateTime PositionDate;

        public double PositionAt(DateTime date)
        {
            double p = Snap.Position ?? 0;
            return Snap.State == PlayState.Playing ? p + (date - PositionDate).TotalSeconds : p;
        }
    }

    private readonly IPlayerBridge[] bridges;
    private readonly Action<Action> post;
    private readonly ArtworkCache cache;
    private readonly Dictionary<PlayerSource, Entry> entries = new();
    private string? artworkKey;
    private Timer? timer;
    private double? timerInterval;
    private bool started;
    private bool menuVisible;

    public NowPlayingService(IEnumerable<IPlayerBridge> bridges, Action<Action> post, ArtworkCache cache)
    {
        this.bridges = bridges.ToArray();
        this.post = post;
        this.cache = cache;
    }

    /// While the menu is open, poll the position every second.
    public bool MenuVisible
    {
        get => menuVisible;
        set { menuVisible = value; SchedulePolling(); }
    }

    public void Start()
    {
        if (started) return;
        started = true;
        foreach (var bridge in bridges)
        {
            var source = bridge.Source;
            bridge.Snapshot += snap => post(() => Apply(snap, source));
            bridge.Start();
        }
    }

    private void SetState(NowPlayingState s)
    {
        State = s;
        StateChanged?.Invoke();
    }

    // MARK: - State merging

    public void Apply(PlayerSnapshot snap, PlayerSource source)
    {
        Log.Trace($"now playing: {source.RawValue()} {snap.State} '{snap.Track?.Title ?? "-"}'");
        var now = DateTime.UtcNow;
        entries.TryGetValue(source, out var old);

        if (snap.State == PlayState.Stopped || snap.Track == null)
        {
            entries.Remove(source);
        }
        else
        {
            var merged = snap;
            if (old != null && old.Snap.Track?.TrackKey == snap.Track.TrackKey)
            {
                if (merged.ArtworkHint == null) merged = merged with { ArtworkHint = old.Snap.ArtworkHint };
                if (merged.Position == null) merged = merged with { Position = old.PositionAt(now) };
                if (merged.Track!.Duration == 0) merged = merged with { Track = merged.Track with { Duration = old.Snap.Track?.Duration ?? 0 } };
            }
            if (merged.Position == null) merged = merged with { Position = 0 };
            bool wasPlaying = old?.Snap.State == PlayState.Playing;
            DateTime? since = snap.State == PlayState.Playing ? (wasPlaying ? old!.PlayingSince : now) : null;
            entries[source] = new Entry { Snap = merged, PlayingSince = since, Updated = now, PositionDate = now };
        }
        Recompute();
    }

    /// Prefer the player that most recently started playing; otherwise the most recently updated paused one.
    private PlayerSource? ActiveSource
    {
        get
        {
            var playing = entries.Where(e => e.Value.Snap.State == PlayState.Playing).ToList();
            if (playing.Count > 0) return playing.MaxBy(e => e.Value.PlayingSince ?? DateTime.MinValue).Key;
            if (entries.Count == 0) return null;
            return entries.MaxBy(e => e.Value.Updated).Key;
        }
    }

    private void Recompute()
    {
        if (ActiveSource is not { } source || !entries.TryGetValue(source, out var e) || e.Snap.Track is not { } track)
        {
            if (State.Source != null || State.Artwork != null)
            {
                artworkKey = null;
                PushHistory(null);
                SetState(new NowPlayingState { ArtworkID = State.ArtworkID + 1 });
            }
            SchedulePolling();
            return;
        }
        SetState(State with
        {
            Source = source,
            Title = track.Title,
            Artist = track.Artist,
            Album = track.Album,
            Duration = track.Duration,
            Position = e.Snap.Position ?? 0,
            PositionDate = e.PositionDate,
            IsPlaying = e.Snap.State == PlayState.Playing,
        });
        Log.Trace($"active: {source.RawValue()} '{track.Title}' playing={State.IsPlaying}");

        var key = $"{source.RawValue()}|{track.ArtworkKey}";
        if (key != artworkKey)
        {
            artworkKey = key;
            _ = LoadArtwork(key, source, track, e.Snap.ArtworkHint);
        }
        SchedulePolling();
    }

    // MARK: - Artwork

    private async Task LoadArtwork(string key, PlayerSource source, TrackInfo track, object? hint)
    {
        Artwork? cached = null;
        try { cached = await cache.Get(key).ConfigureAwait(false); } catch { }
        var done = new TaskCompletionSource<bool>();
        post(() =>
        {
            if (artworkKey != key) { done.SetResult(true); return; }
            if (cached != null) { SetArtwork(cached, key); done.SetResult(true); return; }
            done.SetResult(false);
        });
        if (await done.Task.ConfigureAwait(false)) return;

        var bridge = bridges.FirstOrDefault(b => b.Source == source);
        if (bridge == null) return;
        Artwork? image = null;
        try { image = await bridge.LoadArtwork(track, hint).ConfigureAwait(false); }
        catch (Exception ex) { Log.Info($"artwork load failed: {ex.Message}"); }
        if (image != null) _ = cache.Store(image, key);
        post(() =>
        {
            if (artworkKey != key) return;
            SetArtwork(image, key);
        });
    }

    private void SetArtwork(Artwork? image, string key)
    {
        PushHistory(image == null ? null : key);
        SetState(State with { Artwork = image, ArtworkID = State.ArtworkID + 1 });
    }

    /// The cover being replaced goes on top of the history stack.
    private void PushHistory(string? newKey)
    {
        bool changed = false;
        if (shownArtworkKey is { } oldKey && oldKey != newKey && State.Artwork is { } old)
        {
            int i = historyKeys.IndexOf(oldKey);
            if (i >= 0) { historyKeys.RemoveAt(i); history.RemoveAt(i); }
            historyKeys.Insert(0, oldKey);
            history.Insert(0, old);
            changed = true;
        }
        // The album now showing shouldn't also sit in the stack.
        if (newKey != null)
        {
            int i = historyKeys.IndexOf(newKey);
            if (i >= 0) { historyKeys.RemoveAt(i); history.RemoveAt(i); changed = true; }
        }
        if (history.Count > HistoryLimit)
        {
            history.RemoveRange(HistoryLimit, history.Count - HistoryLimit);
            historyKeys.RemoveRange(HistoryLimit, historyKeys.Count - HistoryLimit);
        }
        shownArtworkKey = newKey;
        if (changed) HistoryChanged?.Invoke();
    }

    // MARK: - Position polling

    private void SchedulePolling()
    {
        bool anyPlaying = entries.Values.Any(e => e.Snap.State == PlayState.Playing);
        // Progress is extrapolated locally; polling just corrects drift. Every second
        // while the menu is open, otherwise rarely to keep idle CPU low.
        double? interval = anyPlaying ? (menuVisible ? 1 : 15) : null;
        if (timerInterval == interval) return;
        timer?.Dispose();
        timer = null;
        timerInterval = interval;
        if (interval is not { } iv) return;
        var period = TimeSpan.FromSeconds(iv);
        timer = new Timer(_ => post(Poll), null, period, period);
        if (menuVisible) Poll();
    }

    private void Poll()
    {
        if (ActiveSource is not { } source || entries[source].Snap.State != PlayState.Playing) return;
        var bridge = bridges.FirstOrDefault(b => b.Source == source);
        if (bridge == null) return;
        _ = PollAsync(bridge, source);
    }

    private async Task PollAsync(IPlayerBridge bridge, PlayerSource source)
    {
        double? pos = null;
        try { pos = await bridge.PollPosition().ConfigureAwait(false); } catch { }
        if (pos is not { } p) return;
        post(() =>
        {
            if (!entries.TryGetValue(source, out var e)) return;
            e.Snap = e.Snap with { Position = p };
            e.PositionDate = DateTime.UtcNow;
            if (ActiveSource == source) SetState(State with { Position = p, PositionDate = e.PositionDate });
        });
    }
}

/// Album art cache: memory + %LOCALAPPDATA%\Vinyl\Cache\Artwork.
public sealed class ArtworkCache
{
    private readonly string dir;
    private readonly LinkedList<(string key, Artwork art)> memory = new();
    private const int MemoryLimit = 12;

    public ArtworkCache(string? directory = null)
    {
        dir = directory ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Vinyl", "Cache", "Artwork");
        try { Directory.CreateDirectory(dir); } catch { }
    }

    private string FileFor(string key)
    {
        var hash = System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(key));
        return Path.Combine(dir, Convert.ToHexString(hash).ToLowerInvariant() + ".img");
    }

    private Artwork? FromMemory(string key)
    {
        lock (memory)
        {
            for (var n = memory.First; n != null; n = n.Next)
                if (n.Value.key == key) { memory.Remove(n); memory.AddFirst(n); return n.Value.art; }
            return null;
        }
    }

    private void Remember(string key, Artwork art)
    {
        lock (memory)
        {
            for (var n = memory.First; n != null; n = n.Next)
                if (n.Value.key == key) { memory.Remove(n); break; }
            memory.AddFirst((key, art));
            while (memory.Count > MemoryLimit) memory.RemoveLast();
        }
    }

    public async Task<Artwork?> Get(string key)
    {
        if (FromMemory(key) is { } m) return m;
        var path = FileFor(key);
        if (!File.Exists(path)) return null;
        var art = Artwork.FromBytes(await File.ReadAllBytesAsync(path).ConfigureAwait(false));
        if (art != null) Remember(key, art);
        return art;
    }

    public async Task Store(Artwork art, string key)
    {
        Remember(key, art);
        try
        {
            var path = FileFor(key);
            var tmp = path + ".tmp";
            await File.WriteAllBytesAsync(tmp, art.Data).ConfigureAwait(false);
            File.Move(tmp, path, overwrite: true);
        }
        catch (Exception e) { Log.Info($"artwork cache write failed: {e.Message}"); }
    }

    // MARK: - Network

    public static readonly HttpClient Http = MakeClient();

    private static HttpClient MakeClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(20) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("Vinyl/0.1");
        return c;
    }

    public static async Task<Artwork?> Download(Uri url)
    {
        try
        {
            using var resp = await Http.GetAsync(url).ConfigureAwait(false);
            if (!resp.IsSuccessStatusCode) return null;
            return Artwork.FromBytes(await resp.Content.ReadAsByteArrayAsync().ConfigureAwait(false));
        }
        catch { return null; }
    }

    /// iTunes Search API fallback; asks for 1000×1000 art. `matched` is true when the
    /// result's album name matches the track's album.
    public static async Task<(Artwork? image, bool matched)> SearchITunes(TrackInfo track)
    {
        var term = string.Join(" ", new[] { track.Artist, track.Album.Length == 0 ? track.Title : track.Album }.Where(s => s.Length > 0));
        if (term.Length == 0) return (null, false);
        var url = new Uri("https://itunes.apple.com/search?term=" + Uri.EscapeDataString(term) + "&entity=album&limit=5");
        List<(string? name, string? art)> results = new();
        try
        {
            using var resp = await Http.GetAsync(url).ConfigureAwait(false);
            using var doc = System.Text.Json.JsonDocument.Parse(await resp.Content.ReadAsStringAsync().ConfigureAwait(false));
            foreach (var r in doc.RootElement.GetProperty("results").EnumerateArray())
            {
                string? Get(string n) => r.TryGetProperty(n, out var v) && v.ValueKind == System.Text.Json.JsonValueKind.String ? v.GetString() : null;
                results.Add((Get("collectionName"), Get("artworkUrl100")));
            }
        }
        catch { return (null, false); }
        var album = track.Album.ToLowerInvariant();
        int matchedIndex = -1;
        if (album.Length > 0)
        {
            matchedIndex = results.FindIndex(r => (r.name ?? "").ToLowerInvariant() == album);
            if (matchedIndex < 0) matchedIndex = results.FindIndex(r => (r.name ?? "").ToLowerInvariant().Contains(album));
        }
        bool matched = matchedIndex >= 0;
        int bestIndex = matched ? matchedIndex : (results.Count > 0 ? 0 : -1);
        if (bestIndex < 0 || results[bestIndex].art is not { } small) return (null, false);
        var big = System.Text.RegularExpressions.Regex.Replace(small, @"/\d+x\d+bb", "/1000x1000bb");
        if (!Uri.TryCreate(big, UriKind.Absolute, out var bigUrl)) return (null, false);
        return (await Download(bigUrl).ConfigureAwait(false), matched);
    }

    /// The Mac app's Apple Music rule, used for every Windows player: the player's own art first;
    /// the iTunes store only when there's none, or it's too small for the sleeve and the store's
    /// result is the same album. Never swap real art for a guess.
    public static async Task<Artwork?> Upgrade(Artwork? embedded, TrackInfo track)
    {
        if (embedded != null && embedded.PixelWidth >= 1000) return embedded;
        var (found, matched) = await SearchITunes(track).ConfigureAwait(false);
        if (found == null) return embedded;
        if (embedded == null) return found;                         // anything beats a blank sleeve
        if (matched && found.PixelWidth > embedded.PixelWidth) return found;  // same album, sharper
        return embedded;
    }
}
