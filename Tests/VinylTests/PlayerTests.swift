import XCTest
@testable import VinylCore

final class PlayerTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)
    private let song = TrackInfo(title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue", duration: 337)

    // MARK: What the players say

    func testStateNamesAreReadInAnyCase() {
        XCTAssertEqual(PlayerSnapshot.state(from: "Playing"), .playing)
        XCTAssertEqual(PlayerSnapshot.state(from: "paused"), .paused)
        XCTAssertEqual(PlayerSnapshot.state(from: "Stopped"), .stopped)
        XCTAssertEqual(PlayerSnapshot.state(from: "fast forwarding"), .stopped)
        XCTAssertEqual(PlayerSnapshot.state(from: nil), .stopped)
    }

    func testSpotifyNotificationGivesMillisecondsAndAPosition() {
        let info: [AnyHashable: Any] = ["Player State": "Playing", "Name": "Blue in Green", "Artist": "Miles Davis",
                                        "Album": "Kind of Blue", "Duration": NSNumber(value: 337_000),
                                        "Playback Position": NSNumber(value: 12.5)]
        let snap = PlayerSnapshot.notification(info, from: .spotify)
        XCTAssertEqual(snap, PlayerSnapshot(state: .playing, track: song, position: 12.5))
        XCTAssertFalse(snap.fromScript)
    }

    func testMusicNotificationHasItsOwnDurationKeyAndNoPosition() {
        let info: [AnyHashable: Any] = ["Player State": "Paused", "Name": "Blue in Green", "Artist": "Miles Davis",
                                        "Album": "Kind of Blue", "Total Time": NSNumber(value: 337_000),
                                        "Playback Position": NSNumber(value: 12.5), "Duration": NSNumber(value: 1)]
        XCTAssertEqual(PlayerSnapshot.notification(info, from: .music), PlayerSnapshot(state: .paused, track: song, position: nil))
    }

    func testNotificationWithMissingFieldsStillGivesASong() {
        let snap = PlayerSnapshot.notification(["Player State": "Playing"], from: .music)
        XCTAssertEqual(snap.track, TrackInfo(title: "", artist: "", album: "", duration: 0))
    }

    func testStoppedOrEmptyNotificationIsStopped() {
        XCTAssertEqual(PlayerSnapshot.notification(["Player State": "Stopped", "Name": "x"], from: .spotify), .stopped)
        XCTAssertEqual(PlayerSnapshot.notification([:], from: .music), .stopped)
    }

    private func list(_ items: [NSAppleEventDescriptor]) -> NSAppleEventDescriptor {
        let l = NSAppleEventDescriptor.list()
        for (i, d) in items.enumerated() { l.insert(d, at: i + 1) }
        return l
    }

    func testSpotifyScriptAnswer() {
        let d = list([.init(string: "playing"), .init(string: "Blue in Green"), .init(string: "Miles Davis"),
                      .init(string: "Kind of Blue"), .init(int32: 337_000), .init(double: 41.25),
                      .init(string: "https://i.scdn.co/image/ab67616d0000b273abc")])
        let snap = PlayerSnapshot.script(d, from: .spotify)
        XCTAssertEqual(snap, PlayerSnapshot(state: .playing, track: song, position: 41.25,
                                            artworkURL: URL(string: "https://i.scdn.co/image/ab67616d0000b273abc"), fromScript: true))
    }

    func testMusicScriptAnswerIsInSecondsAndHasNoCoverAddress() {
        let d = list([.init(string: "paused"), .init(string: "Blue in Green"), .init(string: "Miles Davis"),
                      .init(string: "Kind of Blue"), .init(double: 337), .init(double: 3),
                      .init(string: "https://example.com/not-used")])
        let snap = PlayerSnapshot.script(d, from: .music)
        XCTAssertEqual(snap, PlayerSnapshot(state: .paused, track: song, position: 3, fromScript: true))
    }

    func testStoppedScriptAnswerIsMarkedAsFromTheScript() {
        // A script that answered proves Automation access, even when nothing plays.
        XCTAssertEqual(PlayerSnapshot.script(list([.init(string: "stopped")]), from: .spotify),
                       PlayerSnapshot(state: .stopped, fromScript: true))
        // Not a list at all (the player quit mid-question).
        XCTAssertEqual(PlayerSnapshot.script(.init(string: "playing"), from: .music).state, .stopped)
    }

    func testShortScriptAnswerLeavesTheRestEmpty() {
        let snap = PlayerSnapshot.script(list([.init(string: "playing"), .init(string: "Radio")]), from: .music)
        XCTAssertEqual(snap.track, TrackInfo(title: "Radio", artist: "", album: "", duration: 0))
        XCTAssertNil(snap.position)
        XCTAssertEqual(PlayerSnapshot.script(list([.init(string: "playing")]), from: .spotify).track,
                       TrackInfo(title: "", artist: "", album: "", duration: 0))
    }

    func testDescriptorValues() {
        let l = list([.init(string: "a"), .null(), .init(string: "3,5"), .init(int32: 7), .init(typeCode: 0x6d697373)])
        XCTAssertEqual(l.item(1)?.string, "a")
        XCTAssertNil(l.item(6), "past the end")
        XCTAssertNil(l.item(2)?.string, "AppleScript's missing value is no text")
        XCTAssertNil(l.item(2)?.number)
        XCTAssertNil(l.item(5)?.string, "a type name is no text")
        XCTAssertEqual(l.item(3)?.number, 3.5, "a decimal comma, as AppleScript writes numbers in Italian")
        XCTAssertEqual(l.item(4)?.number, 7)
        XCTAssertEqual(l.number, 0, "what is neither text nor a number counts as zero")
    }

    func testScriptErrorNumbers() {
        XCTAssertEqual(ScriptFailure(code: -1743), .notAuthorized)
        XCTAssertEqual(ScriptFailure(code: -600), .notRunning)
        XCTAssertEqual(ScriptFailure(code: -1728), .failed(-1728))
        XCTAssertEqual(ScriptFailure(code: 0), .failed(0))
    }

    func testPlayers() {
        XCTAssertEqual(PlayerSource(bundleID: "com.spotify.client"), .spotify)
        XCTAssertEqual(PlayerSource(bundleID: "com.apple.Music"), .music)
        XCTAssertNil(PlayerSource(bundleID: "com.apple.Safari"))
        XCTAssertNil(PlayerSource(bundleID: nil))
        XCTAssertEqual(PlayerSource.allCases.map(\.displayName), ["Spotify", "Music"])
        XCTAssertEqual(PlayerSource.allCases.map(\.id), ["spotify", "music"])
    }

    func testKeys() {
        XCTAssertEqual(song.trackKey, "Blue in Green|Miles Davis|Kind of Blue")
        XCTAssertEqual(song.artworkKey, "Miles Davis|Kind of Blue", "songs of one album share a cover")
        let single = TrackInfo(title: "Radio", artist: "DJ", album: "", duration: 0)
        XCTAssertEqual(single.artworkKey, "DJ|Radio")
    }

    // MARK: Merging

    func testStoppedOrSonglessSnapshotRemovesThePlayer() {
        let old = PlayerEntry(snap: PlayerSnapshot(state: .playing, track: song, position: 1), playingSince: t0, updated: t0, positionDate: t0)
        XCTAssertNil(PlayerEntry.merging(.stopped, into: old, now: t0))
        XCTAssertNil(PlayerEntry.merging(PlayerSnapshot(state: .playing), into: old, now: t0))
    }

    func testFirstSnapshotStartsAtZeroWhenItHasNoPosition() {
        let e = PlayerEntry.merging(PlayerSnapshot(state: .playing, track: song), into: nil, now: t0)
        XCTAssertEqual(e?.snap.position, 0)
        XCTAssertEqual(e?.playingSince, t0)
        XCTAssertEqual(e?.updated, t0)
        XCTAssertEqual(e?.positionDate, t0)
    }

    func testSameSongKeepsCoverPositionAndDuration() {
        let cover = URL(string: "https://example.com/c.jpg")
        let old = PlayerEntry(snap: PlayerSnapshot(state: .playing, track: song, position: 10, artworkURL: cover),
                              playingSince: t0, updated: t0, positionDate: t0)
        var bare = song; bare.duration = 0
        let later = t0.addingTimeInterval(5)
        let e = PlayerEntry.merging(PlayerSnapshot(state: .playing, track: bare), into: old, now: later)
        XCTAssertEqual(e?.snap.artworkURL, cover)
        XCTAssertEqual(e?.snap.position, 15, "the old position, moved on by the 5 seconds played since")
        XCTAssertEqual(e?.snap.track?.duration, 337)
        XCTAssertEqual(e?.playingSince, t0, "still the same stretch of playing")
        XCTAssertEqual(e?.positionDate, later)
    }

    func testSnapshotsOwnValuesWin() {
        let old = PlayerEntry(snap: PlayerSnapshot(state: .playing, track: song, position: 10, artworkURL: URL(string: "https://a")),
                              playingSince: t0, updated: t0, positionDate: t0)
        let e = PlayerEntry.merging(PlayerSnapshot(state: .playing, track: song, position: 200, artworkURL: URL(string: "https://b")),
                                    into: old, now: t0.addingTimeInterval(5))
        XCTAssertEqual(e?.snap.position, 200)
        XCTAssertEqual(e?.snap.artworkURL, URL(string: "https://b"))
    }

    func testAnotherSongKeepsNothing() {
        let old = PlayerEntry(snap: PlayerSnapshot(state: .playing, track: song, position: 10, artworkURL: URL(string: "https://a")),
                              playingSince: t0, updated: t0, positionDate: t0)
        let other = TrackInfo(title: "So What", artist: "Miles Davis", album: "Kind of Blue", duration: 0)
        let e = PlayerEntry.merging(PlayerSnapshot(state: .playing, track: other), into: old, now: t0.addingTimeInterval(5))
        XCTAssertNil(e?.snap.artworkURL)
        XCTAssertEqual(e?.snap.position, 0)
        XCTAssertEqual(e?.snap.track?.duration, 0)
    }

    func testPausingAndResumingResetsWhenPlayingBegan() {
        let playing = PlayerEntry(snap: PlayerSnapshot(state: .playing, track: song, position: 10), playingSince: t0, updated: t0, positionDate: t0)
        let t1 = t0.addingTimeInterval(20), t2 = t0.addingTimeInterval(50)
        let paused = PlayerEntry.merging(PlayerSnapshot(state: .paused, track: song), into: playing, now: t1)
        XCTAssertNil(paused?.playingSince)
        XCTAssertEqual(paused?.snap.position, 30)
        XCTAssertEqual(paused?.position(at: t2), 30, "a paused song stays where it is")
        let resumed = PlayerEntry.merging(PlayerSnapshot(state: .playing, track: song), into: paused, now: t2)
        XCTAssertEqual(resumed?.playingSince, t2)
        XCTAssertEqual(resumed?.snap.position, 30)
        XCTAssertEqual(resumed?.position(at: t2.addingTimeInterval(4)), 34)
    }

    func testPositionWithoutOneCountsFromZero() {
        let e = PlayerEntry(snap: PlayerSnapshot(state: .playing, track: song), playingSince: t0, updated: t0, positionDate: t0)
        XCTAssertEqual(e.position(at: t0.addingTimeInterval(3)), 3)
    }

    // MARK: Which player, how often

    private func entry(_ state: PlayerSnapshot.State, since: Date?, updated: Date) -> PlayerEntry {
        PlayerEntry(snap: PlayerSnapshot(state: state, track: song), playingSince: since, updated: updated, positionDate: updated)
    }

    func testThePlayerStartedLastIsShown() {
        XCTAssertNil(Playback.activeSource([:]))
        let both: [PlayerSource: PlayerEntry] = [.spotify: entry(.playing, since: t0, updated: t0.addingTimeInterval(90)),
                                                 .music: entry(.playing, since: t0.addingTimeInterval(30), updated: t0.addingTimeInterval(30))]
        XCTAssertEqual(Playback.activeSource(both), .music)
    }

    func testAPlayingPlayerBeatsAPausedOneUpdatedLater() {
        let e: [PlayerSource: PlayerEntry] = [.spotify: entry(.playing, since: t0, updated: t0),
                                              .music: entry(.paused, since: nil, updated: t0.addingTimeInterval(60))]
        XCTAssertEqual(Playback.activeSource(e), .spotify)
    }

    func testAmongPausedPlayersTheLastUpdatedIsShown() {
        let e: [PlayerSource: PlayerEntry] = [.spotify: entry(.paused, since: nil, updated: t0.addingTimeInterval(60)),
                                              .music: entry(.paused, since: nil, updated: t0)]
        XCTAssertEqual(Playback.activeSource(e), .spotify)
    }

    func testAPlayerWithNoStartTimeCountsAsTheOldest() {
        let dated: [PlayerSource: PlayerEntry] = [.spotify: entry(.playing, since: nil, updated: t0.addingTimeInterval(60)),
                                                  .music: entry(.playing, since: t0, updated: t0)]
        XCTAssertEqual(Playback.activeSource(dated), .music)
        let neither: [PlayerSource: PlayerEntry] = [.spotify: entry(.playing, since: nil, updated: t0),
                                                    .music: entry(.playing, since: nil, updated: t0)]
        XCTAssertNotNil(Playback.activeSource(neither), "one of them is still shown")
    }

    func testPollingOnlyWhilePlaying() {
        XCTAssertNil(Playback.pollInterval(anyPlaying: false, menuVisible: true, fastPolling: true))
        XCTAssertEqual(Playback.pollInterval(anyPlaying: true, menuVisible: true, fastPolling: true), 1)
        XCTAssertEqual(Playback.pollInterval(anyPlaying: true, menuVisible: false, fastPolling: true), 2)
        XCTAssertEqual(Playback.pollInterval(anyPlaying: true, menuVisible: false, fastPolling: false), 15)
    }

    // MARK: Progress and text

    func testElapsedMovesOnlyWhilePlayingAndStaysInsideTheSong() {
        let later = t0.addingTimeInterval(30)
        XCTAssertEqual(Playback.elapsed(position: 100, since: t0, isPlaying: true, duration: 337, at: later), 130)
        XCTAssertEqual(Playback.elapsed(position: 100, since: t0, isPlaying: false, duration: 337, at: later), 100)
        XCTAssertEqual(Playback.elapsed(position: 330, since: t0, isPlaying: true, duration: 337, at: later), 337, "not past the end")
        XCTAssertEqual(Playback.elapsed(position: -5, since: t0, isPlaying: false, duration: 337, at: later), 0)
        XCTAssertEqual(Playback.elapsed(position: 330, since: t0, isPlaying: true, duration: 0, at: later), 360, "a stream has no end")
        XCTAssertEqual(Playback.elapsed(position: -5, since: t0, isPlaying: false, duration: 0, at: later), 0)
    }

    func testTimes() {
        XCTAssertEqual(Playback.time(0), "0:00")
        XCTAssertEqual(Playback.time(59.9), "0:59", "rounded down: the clock never runs ahead")
        XCTAssertEqual(Playback.time(185), "3:05")
        XCTAssertEqual(Playback.time(3599), "59:59")
        XCTAssertEqual(Playback.time(3723), "1:02:03")
    }

    func testMenuSubtitle() {
        XCTAssertEqual(Playback.subtitle(hasSource: false, isPlaying: false, artist: "x", album: "y"), "Play something in Spotify or Music")
        XCTAssertEqual(Playback.subtitle(hasSource: true, isPlaying: true, artist: "Miles Davis", album: "Kind of Blue"), "Miles Davis")
        XCTAssertEqual(Playback.subtitle(hasSource: true, isPlaying: false, artist: "Miles Davis", album: "Kind of Blue"), "Paused · Miles Davis")
        XCTAssertEqual(Playback.subtitle(hasSource: true, isPlaying: true, artist: "", album: "Kind of Blue"), "Kind of Blue")
    }

    func testTitleStaysAMinuteAfterPausing() {
        XCTAssertTrue(Captions.recent(isPlaying: true, pausedAt: nil, now: t0))
        XCTAssertTrue(Captions.recent(isPlaying: false, pausedAt: t0, now: t0.addingTimeInterval(59)))
        XCTAssertFalse(Captions.recent(isPlaying: false, pausedAt: t0, now: t0.addingTimeInterval(60)))
        XCTAssertFalse(Captions.recent(isPlaying: false, pausedAt: nil, now: t0), "never played since the app started")
    }

    func testSongCaption() {
        let hidden = Captions.song(shown: false, title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue")
        XCTAssertNil(hidden.title); XCTAssertNil(hidden.artist)
        let shown = Captions.song(shown: true, title: "Blue in Green", artist: "Miles Davis", album: "Kind of Blue")
        XCTAssertEqual(shown.title, "Blue in Green"); XCTAssertEqual(shown.artist, "Miles Davis")
        XCTAssertEqual(Captions.song(shown: true, title: "News", artist: "", album: "Radio 3").artist, "Radio 3")
    }

    func testProgressLine() {
        XCTAssertNil(Captions.progress(shown: false, elapsed: 10, duration: 100, moving: true))
        XCTAssertNil(Captions.progress(shown: true, elapsed: 10, duration: 0, moving: true), "a stream has no length to show")
        let moving = Captions.progress(shown: true, elapsed: 25, duration: 100, moving: true)
        XCTAssertEqual(moving?.fraction, 0.25); XCTAssertEqual(moving?.perSecond, 0.01)
        let still = Captions.progress(shown: true, elapsed: 25, duration: 100, moving: false)
        XCTAssertEqual(still?.fraction, 0.25); XCTAssertEqual(still?.perSecond, 0)
    }
}
