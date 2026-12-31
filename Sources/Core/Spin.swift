import Foundation

/// The platter's motion: it eases up to 33⅓ rpm on play and coasts down on pause.
/// Angles are counter-clockwise positive; records turn clockwise, so a playing velocity is negative.
public enum SpinMotion {
    public static let rpm: Double = 100.0 / 3.0
    public static let omega: Double = 2 * .pi * rpm / 60          // rad/s
    public static let spinUp: Double = 0.8
    public static let spinDown: Double = 1.2

    /// The velocity to reach, and how long the ramp to it takes.
    public static func target(spinning: Bool) -> (velocity: Double, duration: Double) {
        spinning ? (-omega, spinUp) : (0, spinDown)
    }

    /// How far a ramp is, 0…1, `elapsed` seconds after it began.
    public static func progress(elapsed: Double, duration: Double) -> Double {
        min(1, elapsed / duration)
    }

    /// Velocity `progress` of the way through a ramp (smoothstep: gentle at both ends).
    public static func velocity(from: Double, to: Double, progress p: Double) -> Double {
        from + (to - from) * (p * p * (3 - 2 * p))
    }

    /// Time between two frames, never negative and never more than a tenth of a second (a stalled frame doesn't jump).
    public static func frameTime(now: Double, last: Double) -> Double {
        min(0.1, max(0, now - last))
    }

    /// The angle one frame on, with the velocity going from `velocity` to `next` over `dt`.
    public static func step(angle: Double, velocity: Double, next: Double, dt: Double) -> Double {
        (angle + 0.5 * (velocity + next) * dt).truncatingRemainder(dividingBy: 2 * .pi)
    }

    /// Where a record at full speed is, `elapsed` seconds after it was at `angle`.
    public static func steadyAngle(from angle: Double, elapsed: Double) -> Double {
        (angle - omega * elapsed).truncatingRemainder(dividingBy: 2 * .pi)
    }

    /// Seconds for one turn at full speed.
    public static var turnTime: Double { 2 * .pi / omega }
}
