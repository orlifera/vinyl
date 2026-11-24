using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading.Tasks;
using Vinyl.Core;
using global::Windows.Media.Control;
using global::Windows.Storage.Streams;

namespace Vinyl.Windows;

/// Windows' counterpart of the Mac app's Spotify/Music bridges: the system media sessions
/// (the same source as the volume flyout). No login, no API keys, no permission prompts, and it
/// never launches a player. One bridge per player; the manager routes sessions to them.
public sealed class MediaSessions
{
    public readonly SessionBridge Spotify = new(PlayerSource.Spotify);
    public readonly SessionBridge Music = new(PlayerSource.Music);
    public IPlayerBridge[] Bridges => new IPlayerBridge[] { Spotify, Music };

    private GlobalSystemMediaTransportControlsSessionManager? manager;

    /// Which player a session belongs to, from its AppUserModelID. Matched loosely: Spotify's
    /// desktop build reports "Spotify.exe", the Store build "SpotifyAB.SpotifyMusic_…!Spotify";
    /// Apple Music is "AppleInc.AppleMusicWin_…!App".
    public static PlayerSource? SourceFor(string? aumid)
    {
        if (string.IsNullOrEmpty(aumid)) return null;
        var id = aumid.ToLowerInvariant();
        if (id.Contains("spotify")) return PlayerSource.Spotify;
        if (id.Contains("applemusic") || id.Contains("appleinc.apple") || id.Contains("itunes")) return PlayerSource.Music;
        return null;
    }

    public async Task StartAsync()
    {
        try
        {
            manager = await GlobalSystemMediaTransportControlsSessionManager.RequestAsync();
        }
        catch (Exception e)
        {
            Log.Info($"media sessions unavailable: {e.Message}");
            return;
        }
        manager.SessionsChanged += (_, _) => Sync();
        Sync();
    }

    private void Sync()
    {
        if (manager == null) return;
        IReadOnlyList<GlobalSystemMediaTransportControlsSession> sessions;
        try { sessions = manager.GetSessions(); }
        catch (Exception e) { Log.Info($"GetSessions failed: {e.Message}"); return; }
        var found = new Dictionary<PlayerSource, GlobalSystemMediaTransportControlsSession>();
        foreach (var s in sessions)
        {
            string id;
            try { id = s.SourceAppUserModelId; } catch { continue; }
            var source = SourceFor(id);
            Log.Trace($"media session: '{id}' -> {source?.RawValue() ?? "ignored"}");
            if (source is { } src && !found.ContainsKey(src)) found[src] = s;
        }
        Spotify.Attach(found.GetValueOrDefault(PlayerSource.Spotify));
        Music.Attach(found.GetValueOrDefault(PlayerSource.Music));
    }
}

public sealed class SessionBridge : IPlayerBridge
{
    public PlayerSource Source { get; }
    public event Action<PlayerSnapshot>? Snapshot;

    private GlobalSystemMediaTransportControlsSession? session;
    private readonly object gate = new();
    private int refreshGeneration;

    public SessionBridge(PlayerSource source) { Source = source; }

    public void Start() { }

    internal void Attach(GlobalSystemMediaTransportControlsSession? s)
    {
        lock (gate)
        {
            if (ReferenceEquals(s, session)) return;
            if (session != null)
            {
                session.MediaPropertiesChanged -= OnMedia;
                session.PlaybackInfoChanged -= OnPlayback;
                session.TimelinePropertiesChanged -= OnTimeline;
            }
            session = s;
            if (s != null)
            {
                s.MediaPropertiesChanged += OnMedia;
                s.PlaybackInfoChanged += OnPlayback;
                s.TimelinePropertiesChanged += OnTimeline;
            }
        }
        if (s == null) Snapshot?.Invoke(PlayerSnapshot.Stopped);     // the player quit
        else _ = Refresh();
    }

    private void OnMedia(GlobalSystemMediaTransportControlsSession s, MediaPropertiesChangedEventArgs e) => _ = Refresh();
    private void OnPlayback(GlobalSystemMediaTransportControlsSession s, PlaybackInfoChangedEventArgs e) => _ = Refresh();
    private void OnTimeline(GlobalSystemMediaTransportControlsSession s, TimelinePropertiesChangedEventArgs e) => _ = Refresh();

    private static PlayState StateOf(GlobalSystemMediaTransportControlsSessionPlaybackStatus status) => status switch
    {
        GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing => PlayState.Playing,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus.Paused => PlayState.Paused,
        // Between tracks, or loaded but not started: keep showing it, not spinning.
        GlobalSystemMediaTransportControlsSessionPlaybackStatus.Changing => PlayState.Paused,
        GlobalSystemMediaTransportControlsSessionPlaybackStatus.Opened => PlayState.Paused,
        _ => PlayState.Stopped,
    };

    private static double PositionOf(GlobalSystemMediaTransportControlsSessionTimelineProperties t, bool playing)
    {
        double p = (t.Position - t.StartTime).TotalSeconds;
        if (playing && t.LastUpdatedTime.Year > 2000)
        {
            double since = (DateTimeOffset.Now - t.LastUpdatedTime).TotalSeconds;
            if (since > 0 && since < 3600) p += since;
        }
        return Math.Max(0, p);
    }

    private async Task Refresh()
    {
        GlobalSystemMediaTransportControlsSession? s;
        int gen;
        lock (gate) { s = session; gen = ++refreshGeneration; }
        if (s == null) return;
        try
        {
            var playback = s.GetPlaybackInfo();
            var state = playback == null ? PlayState.Stopped : StateOf(playback.PlaybackStatus);
            if (state == PlayState.Stopped) { Snapshot?.Invoke(PlayerSnapshot.Stopped); return; }
            var props = await s.TryGetMediaPropertiesAsync();
            lock (gate) { if (gen != refreshGeneration || !ReferenceEquals(s, session)) return; }
            if (props == null || string.IsNullOrEmpty(props.Title)) { Snapshot?.Invoke(PlayerSnapshot.Stopped); return; }
            var timeline = s.GetTimelineProperties();
            double duration = timeline == null ? 0 : Math.Max(0, (timeline.EndTime - timeline.StartTime).TotalSeconds);
            double? position = timeline == null ? null : PositionOf(timeline, state == PlayState.Playing);
            var artist = string.IsNullOrEmpty(props.Artist) ? props.AlbumArtist ?? "" : props.Artist;
            var track = new TrackInfo(props.Title ?? "", artist, props.AlbumTitle ?? "", duration);
            Snapshot?.Invoke(new PlayerSnapshot(state, track, position));
        }
        catch (Exception e)
        {
            Log.Trace($"{Source.RawValue()} refresh failed: {e.Message}");
        }
    }

    public Task<double?> PollPosition()
    {
        GlobalSystemMediaTransportControlsSession? s;
        lock (gate) s = session;
        if (s == null) return Task.FromResult<double?>(null);
        try
        {
            var t = s.GetTimelineProperties();
            var playing = s.GetPlaybackInfo()?.PlaybackStatus == GlobalSystemMediaTransportControlsSessionPlaybackStatus.Playing;
            return Task.FromResult<double?>(t == null ? null : PositionOf(t, playing));
        }
        catch { return Task.FromResult<double?>(null); }
    }

    /// The session's thumbnail (usually ~300 px), upgraded from the iTunes store when it's the same
    /// album. Players publish the new thumbnail slightly after the new title, so wait until the
    /// session's title matches the track before reading it.
    public async Task<Artwork?> LoadArtwork(TrackInfo track, object? hint)
    {
        Artwork? embedded = null;
        for (int attempt = 0; attempt < 4 && embedded == null; attempt++)
        {
            if (attempt > 0) await Task.Delay(400 * attempt).ConfigureAwait(false);
            GlobalSystemMediaTransportControlsSession? s;
            lock (gate) s = session;
            if (s == null) break;
            try
            {
                var props = await s.TryGetMediaPropertiesAsync();
                if (props == null || props.Title != track.Title) continue;
                if (props.Thumbnail != null) embedded = await ReadThumbnail(props.Thumbnail).ConfigureAwait(false);
            }
            catch (Exception e) { Log.Trace($"thumbnail read failed: {e.Message}"); }
        }
        return await ArtworkCache.Upgrade(embedded, track).ConfigureAwait(false);
    }

    private static async Task<Artwork?> ReadThumbnail(IRandomAccessStreamReference reference)
    {
        using var stream = await reference.OpenReadAsync();
        using var input = stream.AsStreamForRead();
        using var ms = new MemoryStream();
        await input.CopyToAsync(ms).ConfigureAwait(false);
        return Artwork.FromBytes(ms.ToArray());
    }
}
