import Foundation

/// Which periodic work runs. Nothing runs while the desktop can't be seen (asleep, locked,
/// covered); the progress line doesn't animate in Low Power either.
enum BackgroundWork {
    struct Plan: Equatable {
        /// Tonearm follows the song (every 3 s).
        var armTimer: Bool
        /// Position polled every 2 s (lyrics in sync).
        var fastPolling: Bool
        /// Progress line animated to the song's end.
        var progressAnimated: Bool
        /// Painting slideshow ticking.
        var paintings: Bool
    }

    static func plan(suspended: Bool, lowPower: Bool, playing: Bool, armShown: Bool,
                     lyricsShowing: Bool, paintingsShown: Bool) -> Plan {
        let live = !suspended
        return Plan(armTimer: live && playing && armShown,
                    fastPolling: live && playing && lyricsShowing,
                    progressAnimated: live && !lowPower && playing,
                    paintings: live && paintingsShown)
    }
}
