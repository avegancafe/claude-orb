import CoreGraphics
import Metal
import simd
import Testing
@testable import OrbKit

/// A waiting tower rattles side to side, like a shaken antenna, instead of
/// bobbing harder.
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

    @Test @MainActor func theRendererShakesAWaitingTowersTip() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        renderer.marks = [Self.mark(.waiting)]
        var tips: [SIMD3<Float>] = []
        for k in 0..<12 {
            _ = try renderer.renderOffscreen(width: 64, height: 64, time: 2 + Double(k) / 30)
            tips.append(try #require(renderer.towerTips["s"]))
        }
        #expect(zip(tips, tips.dropFirst()).contains { simd_distance($0, $1) > 0.002 }, "the tip shakes")
    }
}
