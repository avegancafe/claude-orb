import CoreGraphics
import Metal
import simd
import Testing
@testable import OrbKit

/// Clicking a tower makes it wiggle: a springy sideways jiggle that rings
/// down. Clicks on the bare ball still drop a rock (`RainTests`), and clicks
/// off it pass through.
struct TowerClickTests {
    static let view = CGSize(width: 300, height: 300)

    static func mark(facing: SIMD3<Float>, state: LiveState = .done, id: String = "s") -> Mark {
        Mark(anchor: OrbRenderer.objectDirection(forView: facing, time: 0), pull: 0.4, valley: 0.02,
             liveState: state, ended: false, phase: 1.1, waitingSince: state == .waiting ? 0 : nil, sessionID: id)
    }

    /// Where a rest-frame point lands in the view at spin 0 (points, origin
    /// bottom-left), and how near the viewer it is.
    static func project(_ p: SIMD3<Float>) -> (point: CGPoint, depth: Float) {
        let world = OrbRenderer.modelMatrix(spinTime: 0) * SIMD4<Float>(p, 1)
        let pointsPerUnit = Double(min(view.width, view.height)) / 2 * Double(OrbGeometry.projectionScale)
        return (CGPoint(x: view.width / 2 + CGFloat(Double(world.x) * pointsPerUnit),
                        y: view.height / 2 + CGFloat(Double(world.y) * pointsPerUnit)), world.z)
    }

    static func tip(of mark: Mark, height: Float, along direction: SIMD3<Float>? = nil) -> CGPoint {
        project((direction ?? mark.anchor) * (1 + mark.valley + height)).point
    }

    static func hit(_ point: CGPoint, _ marks: [Mark], height: Float = 0.4,
                    tips: [String: SIMD3<Float>] = [:]) -> TowerSpot? {
        var heights: [String: Float] = [:]
        for m in marks { heights[m.sessionID] = height }
        return OrbTowers.hit(point, marks: marks, heights: heights, tips: tips, spinTime: 0, viewSize: view)
    }

    // MARK: Hit-testing

    @Test func aClickOnATowerFindsIt() {
        let mark = Self.mark(facing: simd_normalize([0.7, 0.2, 0.6]))
        #expect(Self.hit(Self.tip(of: mark, height: 0.4), [mark])?.sessionID == "s")
        // Halfway up it too, not just its tip.
        #expect(Self.hit(Self.tip(of: mark, height: 0.2), [mark])?.sessionID == "s")
        // Bare ball well away from it: no tower.
        #expect(Self.hit(CGPoint(x: 100, y: 110), [mark]) == nil)
    }

    @Test func aTowerStandingOutPastTheBallCatchesClicks() {
        // On the silhouette its tip sticks out past the clickable disc, which
        // otherwise passes clicks through.
        let mark = Self.mark(facing: [1, 0, 0.05])
        let tip = Self.tip(of: mark, height: 0.4)
        #expect(!OrbGeometry.isOnBall(tip, viewSize: Self.view))
        #expect(Self.hit(tip, [mark])?.sessionID == "s")
        // The space beside it still passes through.
        #expect(Self.hit(CGPoint(x: tip.x, y: tip.y + 40), [mark]) == nil)
    }

    // MARK: The clickable disc

    @Test func theClickableDiscCoversTheWholeDrawnBall() throws {
        // The ball's own surface swells past the core (a wave, or the
        // droplet's wobble) and can bristle into spikes. A click on that
        // swell is a click on the ball, so it has to land — on the rim —
        // rather than falling through to whatever is behind the orb.
        let pointsPerUnit = Double(min(Self.view.width, Self.view.height)) / 2 * Double(OrbGeometry.projectionScale)
        let middle = CGPoint(x: Self.view.width / 2, y: Self.view.height / 2)
        let swell = CGFloat(1 + OrbGeometry.surfaceReach) * pointsPerUnit
        let onTheSwell = CGPoint(x: middle.x + swell * 0.999, y: middle.y)
        #expect(OrbGeometry.isOnBall(onTheSwell, viewSize: Self.view), "the swell at the rim is the ball")
        let direction = try #require(OrbGeometry.surfaceDirection(at: onTheSwell, spinTime: 0, viewSize: Self.view))
        let world = OrbRenderer.modelMatrix(spinTime: 0) * SIMD4<Float>(direction, 0)
        #expect(abs(world.z) < 0.01, "past the core's silhouette the click lands on the rim: \(world)")
        // Past the disc there's no ball at all: nothing to hit.
        let past = CGPoint(x: middle.x + swell * 1.01, y: middle.y)
        #expect(!OrbGeometry.isOnBall(past, viewSize: Self.view))
        #expect(OrbGeometry.surfaceDirection(at: past, spinTime: 0, viewSize: Self.view) == nil)
    }

    @Test func aTowerBehindTheBallCantBeClicked() {
        let mark = Self.mark(facing: [0, 0, -1])
        #expect(Self.hit(CGPoint(x: Self.view.width / 2, y: Self.view.height / 2), [mark]) == nil)
    }

    @Test func aBumpIsNoTower() {
        let mark = Self.mark(facing: simd_normalize([0.7, 0.2, 0.6]))
        #expect(Self.hit(Self.tip(of: mark, height: 0.02), [mark], height: 0.02) == nil)
        // A mark with no tower drawn (no height) isn't clickable either.
        #expect(OrbTowers.hit(Self.tip(of: mark, height: 0.4), marks: [mark], heights: [:], spinTime: 0,
                              viewSize: Self.view) == nil)
    }

    @Test func aRattledTipIsFoundWhereItWasDrawn() throws {
        let mark = Self.mark(facing: simd_normalize([0.5, 0, 0.85]), state: .waiting)
        let t = stride(from: 1.0, to: 10, by: 0.01).max { simd_length(mark.rattle(at: $0)) < simd_length(mark.rattle(at: $1)) }!
        let drawn = simd_normalize(mark.anchor + mark.rattle(at: t) * 3)
        let spot = try #require(Self.hit(Self.tip(of: mark, height: 0.4, along: drawn), [mark], tips: ["s": drawn]))
        #expect(spot.sessionID == "s")
    }

    @Test func theNearestOfTwoOverlappingTowersWins() {
        // One in front, one straight behind it: the front one.
        let front = Self.mark(facing: simd_normalize([0.6, 0, 0.8]), id: "front")
        let back = Self.mark(facing: simd_normalize([0.6, 0, -0.8]), id: "back")
        #expect(Self.hit(Self.tip(of: front, height: 0.4), [back, front])?.sessionID == "front")
    }

    @Test func sidewaysIsAcrossTheScreenAndFlatOnTheSurface() throws {
        let mark = Self.mark(facing: [0, 0, 1])
        let spot = try #require(Self.hit(CGPoint(x: Self.view.width / 2, y: Self.view.height / 2), [mark]))
        #expect(abs(simd_dot(spot.sideways, mark.anchor)) < 1e-5)
        let onScreen = OrbRenderer.modelMatrix(spinTime: 0) * SIMD4<Float>(spot.sideways, 0)
        #expect(abs(onScreen.x) > 0.99, "sideways on screen: \(onScreen)")
        // On the left or right edge, x points straight out: it uses y.
        let edge = Self.mark(facing: [1, 0, 0.05])
        let side = OrbTowers.sideways(at: edge.anchor, model: OrbRenderer.modelMatrix(spinTime: 0))
        #expect(abs(simd_dot(side, edge.anchor)) < 1e-5 && abs(simd_length(side) - 1) < 1e-5)
    }

    // MARK: The wiggle

    static let spot = TowerSpot(sessionID: "s", sideways: [1, 0, 0])

    @Test func aWiggleSwingsSidewaysAndRingsDown() {
        var wiggles = TowerWiggles()
        wiggles.kick(Self.spot)
        #expect(wiggles.offset(for: "s", at: 10) == .zero, "nothing until the next frame")
        wiggles.advance(to: 10)
        #expect(wiggles.offset(for: "s", at: 10) == .zero, "starts from rest: no jump")
        // A quarter of a swing in, it's near its widest, and only sideways.
        let quarter = .pi / 2 / OrbLook.towerWiggleFrequency
        let swing = wiggles.offset(for: "s", at: 10 + quarter)
        #expect(swing.x > 0.6 * OrbLook.towerWiggle && swing.y == 0 && swing.z == 0)
        // It swings back past the middle: springy, not a single push.
        #expect(wiggles.offset(for: "s", at: 10 + 3 * quarter).x < -0.3 * OrbLook.towerWiggle)
        // Rung down.
        let done = TowerWiggles.spring.ringDownTime
        #expect(simd_length(wiggles.offset(for: "s", at: 10 + done)) < 0.02 * OrbLook.towerWiggle)
        #expect(wiggles.offset(for: "other", at: 10 + quarter) == .zero, "only the clicked tower")
        wiggles.advance(to: 10 + done + 0.1)
        #expect(wiggles.kicks.isEmpty, "forgotten once rung down")
        #expect(done < 4, "settles in a few seconds")
    }

    @Test func pileUpsStayInHand() {
        var wiggles = TowerWiggles()
        for k in 0..<20 {
            wiggles.kick(Self.spot)
            wiggles.advance(to: Double(k) * 0.05)
        }
        for t in stride(from: 0.0, to: 4, by: 0.01) {
            #expect(simd_length(wiggles.offset(for: "s", at: t)) <= 2 * OrbLook.towerWiggle + 1e-6)
        }
    }

    @Test @MainActor func aClickedTowerWigglesOnScreenAndSettles() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        renderer.marks = [Self.mark(facing: simd_normalize([0.5, 0.2, 0.8]))]
        _ = try renderer.renderOffscreen(width: 64, height: 64, time: 2)
        let rest = try #require(renderer.towerTips["s"])
        renderer.wiggle(Self.spot)
        var widest: Float = 0
        for k in 1...30 {
            _ = try renderer.renderOffscreen(width: 64, height: 64, time: 2 + Double(k) / 30)
            widest = max(widest, simd_distance(try #require(renderer.towerTips["s"]), rest))
        }
        #expect(widest > 0.05, "the tip swung \(widest)")
        _ = try renderer.renderOffscreen(width: 64, height: 64, time: 7)
        #expect(simd_distance(try #require(renderer.towerTips["s"]), rest) < 0.01, "and settled")
    }
}
