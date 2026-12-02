import CoreGraphics
import Foundation
import simd

/// A tower a click landed on: whose it is, and which way is sideways on
/// screen at its anchor (a rest-frame tangent there), for its wiggle.
public struct TowerSpot: Equatable, Sendable {
    public var sessionID: String
    public var sideways: SIMD3<Float>

    public init(sessionID: String, sideways: SIMD3<Float>) {
        self.sessionID = sessionID
        self.sideways = sideways
    }
}

/// Clicks on towers: which tower is under the pointer, tested against the
/// towers as drawn (their heights and tip directions, rattle and wiggle
/// included), so a shaking tower is found where it is on screen.
public enum OrbTowers {
    /// Towers lower than this (core radii) can't be clicked: a session that
    /// has ended leaves only its valley, and a tower just rising is a bump.
    static let minimumHeight: Float = 0.04
    /// Points along a tower's axis tested for a hit.
    static let samples = 16

    /// The tower a click at `point` (view points, origin bottom-left) lands
    /// on: the nearest one to the viewer when several overlap. Each tower is
    /// tested along its axis, from its foot on its valley to its tip as
    /// drawn, at its drawn width (`towerWidthScale` narrows Sea Urchin's) or
    /// at least `OrbLook.towerHitRadius` points; parts hidden behind the
    /// ball don't count. `heights` and `tips` are the renderer's
    /// (`OrbRenderer.towerHeights`, `towerTips`); a mark without a height
    /// isn't drawn and can't be hit.
    public static func hit(
        _ point: CGPoint, marks: [Mark], heights: [String: Float], tips: [String: SIMD3<Float>] = [:],
        spinTime: Double, viewSize: CGSize, towerWidthScale: Float = 1,
        rotationSpeed: Float = OrbLook.rotationSpeed, rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> TowerSpot? {
        let model = OrbRenderer.modelMatrix(spinTime: spinTime, rotationSpeed: rotationSpeed, rotation: rotation)
        let side = Double(min(viewSize.width, viewSize.height))
        let pointsPerUnit = side / 2 * Double(OrbGeometry.projectionScale)
        let halfWidth = 0.5 * OrbLook.towerWidth * towerWidthScale
        var best: (mark: Mark, depth: Float)?
        for mark in marks.prefix(OrbLook.maxMarks) {
            guard let height = heights[mark.sessionID], height >= minimumHeight else { continue }
            let foot = mark.anchor * (1 + mark.valley)
            let tip = (tips[mark.sessionID] ?? mark.anchor) * (1 + mark.valley + height)
            for k in 0...samples {
                let s = Float(k) / Float(samples)
                let world = model * SIMD4<Float>(foot + (tip - foot) * s, 1)
                // Behind the ball unless it sticks out past the core's outline.
                let outline = (world.x * world.x + world.y * world.y).squareRoot()
                guard world.z >= 0 || outline > 1 else { continue }
                let x = viewSize.width / 2 + CGFloat(Double(world.x) * pointsPerUnit)
                let y = viewSize.height / 2 + CGFloat(Double(world.y) * pointsPerUnit)
                let width = halfWidth * (1 - (1 - OrbLook.towerTipNarrowness) * s)
                let reach = max(OrbLook.towerHitRadius, Double(width) * pointsPerUnit)
                guard hypot(point.x - x, point.y - y) <= reach else { continue }
                if best.map({ world.z > $0.depth }) ?? true { best = (mark, world.z) }
            }
        }
        guard let mark = best?.mark else { return nil }
        return TowerSpot(sessionID: mark.sessionID, sideways: sideways(at: mark.anchor, model: model))
    }

    /// Which way is sideways on screen at `anchor`: the view's x axis, in the
    /// rest frame, laid flat on the surface there; its y axis where x points
    /// almost straight out (a tower on the left or right edge of the ball).
    static func sideways(at anchor: SIMD3<Float>, model: simd_float4x4) -> SIMD3<Float> {
        let a = simd_normalize(anchor)
        func flat(_ axis: SIMD4<Float>) -> SIMD3<Float> {
            let v = model.transpose * axis
            let d = SIMD3(v.x, v.y, v.z)
            return d - simd_dot(d, a) * a
        }
        let x = flat([1, 0, 0, 0]), y = flat([0, 1, 0, 0])
        let pick = simd_length(x) >= 0.5 ? x : (simd_length(x) >= simd_length(y) ? x : y)
        return simd_normalize(pick)
    }
}

/// Clicked towers wiggling: each click gives its tower's tip a springy
/// sideways jiggle that rings down (`towerWiggle`, on a spring of
/// `towerWiggleFrequency` and `towerWiggleDamping`). It adds to the tip's
/// direction like the waiting rattle (`Mark.rattle`); the base stays
/// planted. It runs on the marks' clock, so on Cel it's on twos.
public struct TowerWiggles: Equatable, Sendable {
    struct Kick: Equatable, Sendable {
        var sessionID: String
        var sideways: SIMD3<Float>
        /// When it landed, on the marks' clock; nil until the next frame.
        var start: Double?
    }
    private(set) var kicks: [Kick] = []

    public init() {}

    static var spring: Spring { Spring(frequency: OrbLook.towerWiggleFrequency, damping: OrbLook.towerWiggleDamping) }

    /// A click on `spot`'s tower: its wiggle starts on the next frame.
    public mutating func kick(_ spot: TowerSpot) {
        kicks.append(Kick(sessionID: spot.sessionID, sideways: simd_normalize(spot.sideways), start: nil))
    }

    /// Moves to `time`: new kicks start now, and ones rung down are dropped.
    public mutating func advance(to time: Double) {
        for k in kicks.indices where kicks[k].start == nil { kicks[k].start = time }
        let done = Self.spring.ringDownTime
        kicks.removeAll { ($0.start.map { time - $0 > done }) ?? false }
    }

    /// How far `sessionID`'s tip is wiggled at `time`: a tangent offset in
    /// the rest frame, capped at twice one kick's swing however many pile up.
    public func offset(for sessionID: String, at time: Double) -> SIMD3<Float> {
        var sum = SIMD3<Float>.zero
        for kick in kicks where kick.sessionID == sessionID {
            guard let start = kick.start else { continue }
            sum += kick.sideways * Float(Self.spring.response(after: time - start))
        }
        sum *= OrbLook.towerWiggle
        let cap = 2 * OrbLook.towerWiggle
        let length = simd_length(sum)
        return length > cap ? sum * (cap / length) : sum
    }
}

extension OrbGeometry {
    /// The orb's own direction under `point` (view points, origin
    /// bottom-left), on the core sphere's near side. Past the silhouette —
    /// the ball's swell at the rim — it's the rim's nearest point, so a
    /// click anywhere on the ball the user sees pokes it; nil off the ball's
    /// drawn disc (`hitRadius`), where there's no ball to hit.
    public static func surfaceDirection(
        at point: CGPoint, spinTime: Double, viewSize: CGSize, rotationSpeed: Float = OrbLook.rotationSpeed,
        rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> SIMD3<Float>? {
        let side = Double(min(viewSize.width, viewSize.height))
        let pointsPerUnit = side / 2 * Double(projectionScale)
        let x = Float(Double(point.x - viewSize.width / 2) / pointsPerUnit)
        let y = Float(Double(point.y - viewSize.height / 2) / pointsPerUnit)
        let r2 = x * x + y * y
        let disc = 1 + hitMargin
        guard r2 < disc * disc else { return nil }
        let world = SIMD4<Float>(x, y, r2 < 1 ? (1 - r2).squareRoot() : 0, 0)
        let model = OrbRenderer.modelMatrix(spinTime: spinTime, rotationSpeed: rotationSpeed, rotation: rotation)
        let object = model.transpose * world
        return simd_normalize(SIMD3<Float>(object.x, object.y, object.z))
    }
}
