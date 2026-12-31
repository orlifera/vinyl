import XCTest
@testable import VinylCore

final class CoreLyricsTests: XCTestCase {
    func testLinesComeOutInOrderOfTime() {
        let lines = LRC.parse("[00:20.00] second\r\n[00:10.00]first\n\n   [00:30:5] third   \nno timestamp")
        XCTAssertEqual(lines, [LyricLine(time: 10, text: "first"), LyricLine(time: 20, text: "second"), LyricLine(time: 30.5, text: "third")])
    }

    func testFractionsOfAnyLength() {
        XCTAssertEqual(LRC.parse("[00:01.5] a")[0].time, 1.5, accuracy: 1e-9)
        XCTAssertEqual(LRC.parse("[00:01.250] a")[0].time, 1.25, accuracy: 1e-9)
        XCTAssertEqual(LRC.parse("[00:07] instrumental")[0].time, 7)
        XCTAssertEqual(LRC.parse("[00:07.00]")[0].text, "", "a pause in the singing")
    }

    func testWhatToShow() {
        let lines = LRC.parse("[00:10.00] a\n[00:20.00] b\n[00:30.00] c")
        let intro = LRC.display(at: 4, in: lines)
        XCTAssertEqual(intro.now, "♪", "a note until the first line")
        XCTAssertEqual(intro.next, "a")
        XCTAssertEqual(intro.wait ?? 0, 6, accuracy: 1e-9)
        let middle = LRC.display(at: 20, in: lines)
        XCTAssertEqual(middle.now, "b"); XCTAssertEqual(middle.next, "c"); XCTAssertEqual(middle.wait ?? 0, 10, accuracy: 1e-9)
        let last = LRC.display(at: 45, in: lines)
        XCTAssertEqual(last.now, "c"); XCTAssertNil(last.next); XCTAssertNil(last.wait)
    }

    func testNextChangeIsNeverScheduledForRightNow() {
        let lines = LRC.parse("[00:10.00] a\n[00:10.01] b")
        XCTAssertEqual(LRC.display(at: 10.005, in: lines).wait, 0.05)
    }

    func testNothingToShowWithoutLines() {
        let none = LRC.display(at: 3, in: [])
        XCTAssertNil(none.now); XCTAssertNil(none.next); XCTAssertNil(none.wait)
    }

    func testTitlesAreCleanedOfWhatTheDatabaseDoesNotList() {
        XCTAssertEqual(LyricsQuery.cleanTitle("Heroes - 2017 Remaster"), "Heroes - 2017 Remaster", "only a suffix that begins with the word")
        XCTAssertEqual(LyricsQuery.cleanTitle("Heroes - Remastered 2017"), "Heroes")
        XCTAssertEqual(LyricsQuery.cleanTitle("Roxanne – Live in Boston"), "Roxanne")
        XCTAssertEqual(LyricsQuery.cleanTitle("Umbrella (feat. JAY-Z)"), "Umbrella")
        XCTAssertEqual(LyricsQuery.cleanTitle("Stay [with Justin Bieber] - Remix"), "Stay")
        XCTAssertEqual(LyricsQuery.cleanTitle("Paranoid Android"), "Paranoid Android")
    }

    func testOnlyTheFirstArtistIsAsked() {
        XCTAssertEqual(LyricsQuery.firstArtist("Rihanna, JAY-Z"), "Rihanna")
        XCTAssertEqual(LyricsQuery.firstArtist("Radiohead"), "Radiohead")
        XCTAssertEqual(LyricsQuery.firstArtist(""), "")
    }

    private func items(_ url: URL) -> [String: String] {
        Dictionary(uniqueKeysWithValues: (URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
    }

    func testQuestionForTheExactSong() {
        let url = LyricsQuery.getURL(title: "Umbrella (feat. JAY-Z)", artist: "Rihanna, JAY-Z", album: "Good Girl Gone Bad", duration: 275.6)
        XCTAssertEqual(url.host, "lrclib.net"); XCTAssertEqual(url.path, "/api/get")
        XCTAssertEqual(items(url), ["artist_name": "Rihanna", "track_name": "Umbrella", "album_name": "Good Girl Gone Bad", "duration": "276"])
    }

    func testAlbumAndDurationAreLeftOutWhenUnknown() {
        let url = LyricsQuery.getURL(title: "News & Weather", artist: "Radio 3", album: "", duration: 0)
        XCTAssertEqual(items(url), ["artist_name": "Radio 3", "track_name": "News & Weather"])
        XCTAssertTrue(url.absoluteString.contains("News%20%26%20Weather"), "the & must not split the title: \(url)")
    }

    func testSearchQuestion() {
        let url = LyricsQuery.searchURL(title: "Heroes - Remastered 2017", artist: "David Bowie")
        XCTAssertEqual(url.path, "/api/search")
        XCTAssertEqual(items(url), ["track_name": "Heroes", "artist_name": "David Bowie"])
    }

    func testSongKey() {
        XCTAssertEqual(LyricsQuery.key(title: "Heroes", artist: "David Bowie", album: "\"Heroes\""), "Heroes|David Bowie|\"Heroes\"")
    }

    func testAnswerForTheExactSong() throws {
        let synced = try LyricsQuery.lines(inSong: Data(#"{"plainLyrics": "a\nb", "syncedLyrics": "[00:01.00] a\n[00:02.00] b"}"#.utf8))
        XCTAssertEqual(synced.map(\.text), ["a", "b"])
        XCTAssertEqual(try LyricsQuery.lines(inSong: Data(#"{"plainLyrics": "a", "syncedLyrics": null}"#.utf8)), [], "plain lyrics can't be shown in time")
        XCTAssertEqual(try LyricsQuery.lines(inSong: Data("[]".utf8)), [])
        XCTAssertThrowsError(try LyricsQuery.lines(inSong: Data("<html>".utf8)), "an answer that isn't JSON is an error, so it's asked again later")
    }

    func testSearchSkipsOtherVersionsOfTheSong() throws {
        let json = """
        [{"duration": 400, "syncedLyrics": "[00:01.00] live version"},
         {"duration": 243, "syncedLyrics": null},
         {"duration": 245.5, "syncedLyrics": "[00:01.00] album version"},
         {"duration": 244, "syncedLyrics": "[00:01.00] another pressing"}]
        """
        XCTAssertEqual(try LyricsQuery.lines(inSearch: Data(json.utf8), duration: 244).map(\.text), ["album version"])
        XCTAssertEqual(try LyricsQuery.lines(inSearch: Data(json.utf8), duration: 0).map(\.text), ["live version"], "length unknown: the first with lyrics")
        XCTAssertEqual(try LyricsQuery.lines(inSearch: Data(json.utf8), duration: 100), [])
    }

    func testSearchResultWithoutALengthIsTaken() throws {
        let json = #"[{"syncedLyrics": "[00:01.00] no length given"}]"#
        XCTAssertEqual(try LyricsQuery.lines(inSearch: Data(json.utf8), duration: 244).map(\.text), ["no length given"])
    }

    func testSearchAnswerOfAnotherShape() throws {
        XCTAssertEqual(try LyricsQuery.lines(inSearch: Data(#"{"message": "busy"}"#.utf8), duration: 244), [])
        XCTAssertThrowsError(try LyricsQuery.lines(inSearch: Data("busy".utf8), duration: 244))
    }
}
