import CoreGraphics

/// Geometry of the room scenes' live deck parts (tonearm, volume fader, painting), shared by the
/// Mac scene and the TV export. Plate points, y down.
public struct DeckGeometry: Codable, Equatable {
    /// The tonearm in 3D: `ground` is the deck point under the pivot; heights are straight up on
    /// screen; angles are in the deck's plane, whose depth the view squashes by `squash`.
    public struct Arm: Codable, Equatable {
        public var ground: CGPoint
        public var pivotHeight, recordHeight, squash, length, angle0, rest: CGFloat

        public init(ground: CGPoint, pivotHeight: CGFloat, recordHeight: CGFloat, squash: CGFloat, length: CGFloat,
                    angle0: CGFloat, rest: CGFloat) {
            self.ground = ground
            self.pivotHeight = pivotHeight
            self.recordHeight = recordHeight
            self.squash = squash
            self.length = length
            self.angle0 = angle0
            self.rest = rest
        }
    }

    public var arm: Arm
    public var volumeFrom, volumeTo: CGPoint
    public var wallArt: CGRect

    public init(arm: Arm, volumeFrom: CGPoint, volumeTo: CGPoint, wallArt: CGRect) {
        self.arm = arm
        self.volumeFrom = volumeFrom
        self.volumeTo = volumeTo
        self.wallArt = wallArt
    }

    public static let plateSize = CGSize(width: 1920, height: 1080)

    /// plates.json entries for the TV (normalized to the plate, as the rest of plates.json).
    public func plateJSON() -> [String: Any] {
        let w = Double(Self.plateSize.width), h = Double(Self.plateSize.height)
        func n(_ p: CGPoint) -> [Double] { [Double(p.x) / w, Double(p.y) / h] }
        return [
            "arm": ["ground": n(arm.ground), "pivotHeight": Double(arm.pivotHeight), "recordHeight": Double(arm.recordHeight),
                    "squash": Double(arm.squash), "length": Double(arm.length), "angle0": Double(arm.angle0),
                    "rest": Double(arm.rest)],
            "volume": ["from": n(volumeFrom), "to": n(volumeTo)],
            "wallArt": ["box": [Double(wallArt.minX) / w, Double(wallArt.minY) / h,
                                Double(wallArt.width) / w, Double(wallArt.height) / h]],
        ]
    }
}

public extension DeckGeometry.Arm {
    /// Deck-plane angle that puts the stylus `d` (plate points, record radius units) from the
    /// record's centre: the arm swings on a circle round the pivot, so solve the triangle and
    /// take the solution nearer the drawn (playing) pose.
    func angle(stylusDistance d: CGFloat, recordCenter: CGPoint) -> CGFloat {
        let cx = Double(recordCenter.x - ground.x)
        let cy = Double(recordCenter.y + recordHeight - ground.y) / Double(squash)
        let c = hypot(cx, cy), phi = atan2(cy, cx), L = Double(length), dd = Double(d)
        let k = (L * L + c * c - dd * dd) / (2 * L * c)
        let off = acos(max(-1, min(1, k)))
        let a1 = phi + off, a2 = phi - off
        return CGFloat(abs(a1 - Double(angle0)) < abs(a2 - Double(angle0)) ? a1 : a2)
    }

    /// Playing angle for song progress 0…1 (stylus from 0.93 R in to 0.38 R); 0.25 if unknown.
    func angle(forProgress p: Double?, recordCenter: CGPoint, recordRadius r: CGFloat) -> CGFloat {
        let f = CGFloat(min(1, max(0, p ?? 0.25)))
        return angle(stylusDistance: r * (0.93 - 0.55 * f), recordCenter: recordCenter)
    }

    /// Screen point for a spot `u` along and `v` across the arm (deck plane) at `angle`, `height` up.
    func project(angle: CGFloat, u: CGFloat, v: CGFloat, height: CGFloat) -> CGPoint {
        let ex = cos(angle), ey = sin(angle)
        return CGPoint(x: ground.x + u * ex - v * ey, y: ground.y + (u * ey + v * ex) * squash - height)
    }
}
