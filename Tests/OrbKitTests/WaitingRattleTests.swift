import CoreGraphics
import Metal
import simd
import Testing
@testable import OrbKit

/// A waiting tower rattles side to side, like a shaken antenna, instead of
/// bobbing harder; its pin rides the tip.
struct WaitingRattleTests {
    static let view = CGSize(width: 300, height: 300)

    static func mark(_ state: LiveState, waitingSince: Double? = 0, facing: SIMD3<Float> = [0, 0, 1]) -> Mark {
        Mark(anchor: OrbRenderer.objectDirection(forView: facing, time: 0), pull: 0.4, valley: 0.02,
             liveState: state, ended: false, phase: 1.1,
             waitingSince: state == .waiting ? waitingSince : nil, sessionID: "s")
    }

    @Test func onlyAWaitingTowerRattles() {
        var ended = Self.mark(.waiting)
        ended.ended = true
        for t in stride(from: 0.0, to: 10, by: 0.05) {
            #expect(Self.mark(.working).rattle(at: t) == .zero)
            #expect(Self.mark(.done).rattle(at: t) == .zero)
            #expect(ended.rattle(at: t) == .zero)
        }
        let biggest = stride(from: 1.0, to: 10, by: 0.01).map { simd_length(Self.mark(.waiting).rattle(at: $0)) }.max()!
        #expect(biggest > 0.5 * OrbLook.waitingRattle)
    }

    @Test func itSwingsAcrossTheSurfaceWithinBounds() {
        let mark = Self.mark(.waiting)
        for t in stride(from: 1.0, to: 30, by: 0.013) {
            let r = mark.rattle(at: t)
            #expect(abs(simd_dot(r, mark.anchor)) < 1e-5, "sideways only: along the surface")
            #expect(simd_length(r) <= OrbLook.waitingRattle * 1.07)
        }
    }

    @Test func itIsQuickAndIrregular() {
        // Like a rattled antenna: many reversals a second, never a clean
        // period (the gaps between reversals vary).
        let mark = Self.mark(.waiting)
        let helper: SIMD3<Float> = abs(mark.anchor.y) < 0.99 ? [0, 1, 0] : [1, 0, 0]
        let a = simd_normalize(simd_cross(mark.anchor, helper))
        let b = simd_cross(mark.anchor, a)
        let across = a * cos(mark.phase + 1.3) + b * sin(mark.phase + 1.3)
        let xs = stride(from: 2.0, to: 6, by: 1.0 / 240).map { simd_dot(mark.rattle(at: $0), across) }
        var reversals: [Int] = []
        for i in 2..<xs.count where (xs[i] - xs[i - 1]) * (xs[i - 1] - xs[i - 2]) < 0 { reversals.append(i) }
        #expect(reversals.count >= 4 * 8, "at least 8 reversals a second: \(reversals.count) in 4 s")
        let gaps = zip(reversals.dropFirst(), reversals).map { $0 - $1 }
        #expect(gaps.max()! > 2 * gaps.min()!, "irregular gaps")
    }

    @Test func itEasesInAsTheWaitStarts() {
        let mark = Self.mark(.waiting, waitingSince: 5)
        #expect(mark.rattle(at: 5) == .zero)
        #expect(mark.rattle(at: 4) == .zero)
        let early = (0..<50).map { simd_length(mark.rattle(at: 5 + 0.05 + Double($0) * 1e-3)) }.max()!
        #expect(early < 0.2 * OrbLook.waitingRattle)
    }

    @Test func aWaitingTowerNoLongerBobsHarder() {
        // Its height keeps only the gentle flutter a quiet tower has.
        let waiting = Self.mark(.waiting)
        for t in stride(from: 0.0, to: 120, by: 0.1) {
            #expect(abs(waiting.target(at: t) - 0.4) <= 0.4 * OrbLook.idleFlutterAmount + 1e-6)
        }
    }

    @Test func aHeldPoseHoldsItsRattle() {
        let mark = Self.mark(.waiting)
        #expect(mark.rattle(at: 3.25) == mark.rattle(at: 3.25))
        #expect(mark.rattle(at: 3.25) != mark.rattle(at: 3.25 + 1.0 / 12))
    }

    @Test func thePinRidesTheTipAndCanStillBeClicked() throws {
        let mark = Self.mark(.waiting)
        // Find a moment the tip is well off to one side.
        let t = stride(from: 1.0, to: 10, by: 0.01).max { simd_length(mark.rattle(at: $0)) < simd_length(mark.rattle(at: $1)) }!
        let heads = OrbPins.heads([mark], heights: ["s": 0.4], at: t, towerWidth: OrbLook.towerWidth)
        let head = try #require(heads["s"])
        let still = OrbPins.head(of: mark, height: 0.4)
        let tip = simd_normalize(mark.anchor + mark.rattle(at: t))
        #expect(simd_dot(simd_normalize(head), tip) > 0.99999, "the pin stands along the rattled tip")
        #expect(simd_distance(head, still) > 0.03, "and moves with it")
        // Hit-testing finds it where it was drawn, not where it would stand still.
        let spot = try #require(OrbPins.spots(marks: [mark], heads: heads, spinTime: 0, viewSize: Self.view).first)
        let resting = try #require(OrbPins.spots(marks: [mark], spinTime: 0, viewSize: Self.view).first)
        #expect(hypot(spot.centre.x - resting.centre.x, spot.centre.y - resting.centre.y) > 3)
        #expect(OrbPins.hit(spot.centre, marks: [mark], heads: heads, spinTime: 0, viewSize: Self.view)?.sessionID == "s")
    }

    @Test func thePinsBaseStaysOnTheTower() {
        // Off to the side, the stem still starts on the tower (no higher
        // than its tip, a little lower where the tower slopes).
        let mark = Self.mark(.waiting)
        let d = simd_normalize(mark.anchor + simd_normalize(simd_cross(mark.anchor, [0, 1, 0])) * OrbLook.waitingRattle)
        let base = OrbPins.base(of: mark, height: 0.4, along: d, towerWidth: OrbLook.towerWidth)
        #expect(base < 1 + 0.4 + mark.valley && base > 1 + 0.4 * 0.85 + mark.valley)
    }

    @Test @MainActor func theRendererShakesAWaitingTowersPin() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        renderer.marks = [Self.mark(.waiting)]
        var heads: [SIMD3<Float>] = []
        for k in 0..<12 {
            _ = try renderer.renderOffscreen(width: 64, height: 64, time: 2 + Double(k) / 30)
            heads.append(try #require(renderer.pinHeads["s"]))
        }
        #expect(zip(heads, heads.dropFirst()).contains { simd_distance($0, $1) > 0.002 }, "the pin shakes")
        renderer.marks = [Self.mark(.done)]
        _ = try renderer.renderOffscreen(width: 64, height: 64, time: 3)
        #expect(renderer.pinHeads.isEmpty)
    }
}
