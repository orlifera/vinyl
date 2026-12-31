import Foundation

/// Which periodic work runs. Nothing runs while the desktop can't be seen (asleep, locked,
/// covered); the progress line doesn't animate in Low Power either.
public enum BackgroundWork {
    public struct Plan: Equatable {
        /// Tonearm follows the song (every 3 s).
        public var armTimer: Bool
        /// Position polled every 2 s (lyrics in sync).
        public var fastPolling: Bool
        /// Progress line animated to the song's end.
        public var progressAnimated: Bool
        /// Painting slideshow ticking.
        public var paintings: Bool

        public init(armTimer: Bool, fastPolling: Bool, progressAnimated: Bool, paintings: Bool) {
            self.armTimer = armTimer
            self.fastPolling = fastPolling
            self.progressAnimated = progressAnimated
            self.paintings = paintings
        }
    }

    public static func plan(suspended: Bool, lowPower: Bool, playing: Bool, armShown: Bool,
                     lyricsShowing: Bool, paintingsShown: Bool) -> Plan {
        let live = !suspended
        return Plan(armTimer: live && playing && armShown,
                    fastPolling: live && playing && lyricsShowing,
                    progressAnimated: live && !lowPower && playing,
                    paintings: live && paintingsShown)
    }
}
