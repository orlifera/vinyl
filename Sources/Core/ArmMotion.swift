import CoreGraphics
import Foundation

/// Timing of a tonearm move: lift (first 18%), swing (eased), set down (last 18%).
public enum ArmMotion {
    public static let duration: CFTimeInterval = 1.7
    public static let maxLift: CGFloat = 12

    public static func state(from: CGFloat, to: CGFloat, t: Double) -> (angle: CGFloat, lift: CGFloat) {
        let t = min(1, max(0, t))
        var swing = min(1, max(0, (t - 0.18) / 0.64))
        swing = swing * swing * (3 - 2 * swing)
        var up = t < 0.18 ? t / 0.18 : t > 0.82 ? (1 - t) / 0.18 : 1
        up = up * up * (3 - 2 * up)
        return (from + (to - from) * CGFloat(swing), maxLift * CGFloat(up))
    }

    /// Big moves (rest ↔ record) are animated; small ones (following the song) aren't.
    public static func isBigMove(from: CGFloat, to: CGFloat) -> Bool { abs(to - from) > 0.08 }
}

public extension DeckGeometry.Arm {
    /// Everything the arm can sweep over, in plate points (y down): what the live layer draws.
    var swingRegion: CGRect {
        let reach = length + 40
        return CGRect(x: ground.x - reach, y: ground.y - pivotHeight - 50,
                      width: 2 * reach, height: pivotHeight + 50 + reach * squash + 30)
    }

    /// Height above the deck of the spot `u` along the arm: from the pivot down to just over the
    /// record at the stylus, plus the `lift` of a move (most at the stylus).
    func height(at u: CGFloat, lift: CGFloat) -> CGFloat {
        let f = max(0, u) / length
        return pivotHeight * (1 - f) + (recordHeight + 3) * f + lift * f
    }

    /// Sideways offset of the S-shaped tube at `u` along the arm.
    func bend(at u: CGFloat) -> CGFloat {
        0.055 * length * sin(2 * .pi * min(1, max(0, u / (length * 0.86))))
    }
}

public extension DeckGeometry {
    /// Where the volume fader's cap sits (plate points, y down) for a volume of 0…1; the middle when unknown.
    func faderPoint(volume: Double?) -> CGPoint {
        let v = CGFloat(volume ?? 0.5)
        return CGPoint(x: volumeFrom.x + (volumeTo.x - volumeFrom.x) * v, y: volumeFrom.y + (volumeTo.y - volumeFrom.y) * v)
    }
}
