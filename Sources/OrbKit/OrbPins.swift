import CoreGraphics
import Foundation
import simd

/// Where a waiting session's pin is in the view, for hit-testing clicks.
public struct PinSpot: Equatable, Sendable {
    public var sessionID: String
    /// The pin head's centre, in view points (origin bottom-left).
    public var centre: CGPoint
    /// How close a click must land to the centre to hit the pin, in points.
    public var hitRadius: CGFloat
    /// How far towards the viewer the head is (larger is nearer).
    public var depth: Float
}

/// Pins: a small red marker at the tip of each waiting session's tower. A
/// pin rides the orb's rotation and its tower's sideways rattle
/// (`Mark.rattle`) but never moves with the waves: it stands along the
/// rattled tip's direction, raised by its tower (as high as the tower stands
/// there) and valley.
public enum OrbPins {
    /// The marks that get a pin: the waiting ones.
    static func pinned(_ marks: [Mark]) -> [Mark] {
        marks.prefix(OrbLook.maxMarks).filter { $0.liveState == .waiting }
    }

    /// Where a pin's stem starts, along its anchor, in object units.
    /// `height` is its tower's, as drawn.
    static func base(of mark: Mark, height: Float) -> Float { 1 + max(height, 0) + mark.valley }

    /// The direction a pin stands along at `time`: its tower's tip, rattled.
    static func direction(of mark: Mark, at time: Double?) -> SIMD3<Float> {
        simd_normalize(mark.anchor + (time.map { mark.rattle(at: $0) } ?? .zero))
    }

    /// Where its stem starts along that direction: as high as the tower
    /// stands there (its tip, mostly, as the shader's `markField` draws it).
    static func base(of mark: Mark, height: Float, along d: SIMD3<Float>, towerWidth: Float) -> Float {
        let angle = acos(min(1, simd_dot(simd_normalize(mark.anchor), d)))
        let body = exp(-3 * (angle / towerWidth) * (angle / towerWidth))
        let share = body + (1 - body) * OrbLook.towerTipShare
        return 1 + max(height, 0) * share + mark.valley
    }

    /// The pin head's centre in object space, at `time` (nil: unrattled).
    static func head(
        of mark: Mark, height: Float, at time: Double? = nil, towerWidth: Float = OrbLook.towerWidth
    ) -> SIMD3<Float> {
        let d = direction(of: mark, at: time)
        return d * (base(of: mark, height: height, along: d, towerWidth: towerWidth) + OrbLook.pinStemLength)
    }

    /// Per-instance data for the pin shader: direction (xyz) and stem base
    /// (w), at `time`. `heights` are the towers' as drawn, by session.
    static func instanceData(
        _ marks: [Mark], heights: [String: Float], at time: Double? = nil, towerWidth: Float = OrbLook.towerWidth
    ) -> [SIMD4<Float>] {
        pinned(marks).map {
            let d = direction(of: $0, at: time)
            return SIMD4<Float>(d, base(of: $0, height: heights[$0.sessionID] ?? $0.pull, along: d, towerWidth: towerWidth))
        }
    }

    /// Each pin's head as drawn at `time`, by session.
    static func heads(
        _ marks: [Mark], heights: [String: Float], at time: Double?, towerWidth: Float
    ) -> [String: SIMD3<Float>] {
        var out: [String: SIMD3<Float>] = [:]
        for mark in pinned(marks) {
            out[mark.sessionID] = head(
                of: mark, height: heights[mark.sessionID] ?? mark.pull, at: time, towerWidth: towerWidth)
        }
        return out
    }

    /// The visible pins in a view of `viewSize` points, nearest first. Pins
    /// on the far side, hidden behind the ball, are left out. `heights` are
    /// the towers' as drawn (`OrbRenderer.towerHeights`); a mark without one
    /// stands at its pull. `heads` are the pins' heads as drawn
    /// (`OrbRenderer.pinHeads`, rattle included) and win over both.
    public static func spots(
        marks: [Mark], heights: [String: Float] = [:], heads: [String: SIMD3<Float>] = [:], spinTime: Double,
        viewSize: CGSize,
        rotationSpeed: Float = OrbLook.rotationSpeed, rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> [PinSpot] {
        let model = OrbRenderer.modelMatrix(spinTime: spinTime, rotationSpeed: rotationSpeed, rotation: rotation)
        let side = Double(min(viewSize.width, viewSize.height))
        let pointsPerUnit = side / 2 * Double(OrbGeometry.projectionScale)
        let headRadius = max(OrbLook.pinHitRadius, Double(OrbLook.pinHeadRadius) * pointsPerUnit * 1.5)
        return pinned(marks).compactMap { mark in
            let drawn = heads[mark.sessionID] ?? head(of: mark, height: heights[mark.sessionID] ?? mark.pull)
            let world = model * SIMD4<Float>(drawn, 1)
            // Behind the ball unless it sticks out past the core's outline.
            let outline = (world.x * world.x + world.y * world.y).squareRoot()
            guard world.z >= 0 || outline > 1.05 else { return nil }
            let centre = CGPoint(
                x: viewSize.width / 2 + CGFloat(Double(world.x) * pointsPerUnit),
                y: viewSize.height / 2 + CGFloat(Double(world.y) * pointsPerUnit))
            return PinSpot(sessionID: mark.sessionID, centre: centre, hitRadius: CGFloat(headRadius), depth: world.z)
        }.sorted { $0.depth > $1.depth }
    }

    /// The pin a click at `point` (view points, origin bottom-left) lands on:
    /// the nearest one to the viewer when several overlap.
    public static func hit(
        _ point: CGPoint, marks: [Mark], heights: [String: Float] = [:], heads: [String: SIMD3<Float>] = [:],
        spinTime: Double, viewSize: CGSize,
        rotationSpeed: Float = OrbLook.rotationSpeed, rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> PinSpot? {
        spots(marks: marks, heights: heights, heads: heads, spinTime: spinTime, viewSize: viewSize, rotationSpeed: rotationSpeed,
              rotation: rotation)
            .first { spot in
            hypot(point.x - spot.centre.x, point.y - spot.centre.y) <= spot.hitRadius
        }
    }

    /// The orb's own direction under `point` (view points, origin
    /// bottom-left), on the core sphere's near side; nil off the core.
    public static func surfaceDirection(
        at point: CGPoint, spinTime: Double, viewSize: CGSize, rotationSpeed: Float = OrbLook.rotationSpeed,
        rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> SIMD3<Float>? {
        let side = Double(min(viewSize.width, viewSize.height))
        let pointsPerUnit = side / 2 * Double(OrbGeometry.projectionScale)
        let x = Float(Double(point.x - viewSize.width / 2) / pointsPerUnit)
        let y = Float(Double(point.y - viewSize.height / 2) / pointsPerUnit)
        let r2 = x * x + y * y
        guard r2 < 1 else { return nil }
        let world = SIMD4<Float>(x, y, (1 - r2).squareRoot(), 0)
        let model = OrbRenderer.modelMatrix(spinTime: spinTime, rotationSpeed: rotationSpeed, rotation: rotation)
        let object = model.transpose * world
        return simd_normalize(SIMD3<Float>(object.x, object.y, object.z))
    }
}
