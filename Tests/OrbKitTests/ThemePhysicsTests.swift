import simd
import Testing
@testable import OrbKit

/// Each theme's physics under the towers' wave simulation: Jelly jiggles
/// long, Sea urchin moves under heavy drag, and none blows up.
struct ThemePhysicsTests {
    static let levels = FluidTests.levels
    static let anchor = FluidTests.anchor

    /// A tower rising from flat under `motion`: its heights, every 1/60 s for `seconds`.
    static func rise(_ motion: OrbTheme.Motion, seconds: Double = 8) -> (heights: [Float], target: Float) {
        let fluid = OrbFluid(renderLevels: levels, motion: motion)
        fluid.advance(to: 0, marks: [])
        let live = [FluidTests.mark(.working)]
        var heights: [Float] = []
        for t in stride(from: 1.0 / 60, through: seconds, by: 1.0 / 60) {
            fluid.advance(to: t, marks: live)
            heights.append(fluid.towerHeight("a"))
        }
        return (heights, live[0].target(at: seconds))
    }

    static let ferrofluidRise = rise(.standard)
    static let jellyRise = rise(.jelly)
    static let urchinRise = rise(.urchin)

    static func overshoot(_ r: (heights: [Float], target: Float)) -> Float { r.heights.max()! / r.target }

    /// Seconds until the tower stays within 5% of its pull.
    static func settleTime(_ r: (heights: [Float], target: Float)) -> Double {
        let last = r.heights.lastIndex { abs($0 - r.target) > 0.05 * r.target } ?? 0
        return Double(last + 1) / 60
    }

    /// Wave energy left `after` seconds past a snap-back's peak, as a share of the peak.
    static func waveRetention(_ motion: OrbTheme.Motion, after: Double = 2) -> Double {
        // Without raindrops, so only the tower's waves are measured.
        var motion = motion
        motion.raindropStrength = 0
        let fluid = OrbFluid(renderLevels: levels, motion: motion)
        let mark = FluidTests.mark(.working)
        fluid.advance(to: 0, marks: [mark])
        for t in stride(from: 0.1, through: 4, by: 0.1) { fluid.advance(to: t, marks: [mark]) }
        var done = mark
        done.liveState = .done
        var peak = 0.0, peakTime = 4.0
        for t in stride(from: 4.05, through: 6, by: 0.05) {
            fluid.advance(to: t, marks: [done])
            if fluid.energy > peak { peak = fluid.energy; peakTime = t }
        }
        fluid.advance(to: peakTime + after, marks: [done])
        return fluid.energy / peak
    }

    @Test func jellyJigglesLongerAndSpringierThanFerrofluid() {
        #expect(Self.overshoot(Self.jellyRise) > Self.overshoot(Self.ferrofluidRise))
        #expect(Self.settleTime(Self.jellyRise) > 1.5 * Self.settleTime(Self.ferrofluidRise))
        #expect(Self.waveRetention(.jelly) > Self.waveRetention(.standard), "jelly should slosh on")
    }

    @Test func urchinSpinesMoveUnderHeavyDrag() {
        // Not much past its pull (the magnet's sudden appearance still kicks
        // it a little), and slow to get there.
        #expect(Self.overshoot(Self.urchinRise) < 1.2)
        #expect(Self.overshoot(Self.urchinRise) < Self.overshoot(Self.ferrofluidRise))
        let (h, target) = Self.urchinRise
        let halfway = h.firstIndex { $0 >= 0.5 * target }!
        let (f, fTarget) = Self.ferrofluidRise
        let fHalfway = f.firstIndex { $0 >= 0.5 * fTarget }!
        #expect(halfway > fHalfway, "spines should rise slower than Ferrofluid's towers")
        // Muffled ripples: they die away faster than Ferrofluid's.
        #expect(Self.waveRetention(.urchin) < Self.waveRetention(.standard))
    }

    @Test func urchinSpinesSwayInACurrentOutOfStep() {
        let motion = OrbTheme.Motion.urchin
        var a = FluidTests.mark(.working, id: "a")
        a.phase = 0.4
        var b = a
        b.phase = 2.6
        let times = stride(from: 0.0, to: 20, by: 0.1)
        let swayA = times.map { a.currentSway(at: $0, motion: motion) }
        let swayB = times.map { b.currentSway(at: $0, motion: motion) }
        #expect(swayA.allSatisfy { abs($0) <= motion.currentSway + 1e-6 })
        #expect(swayA.max()! > 0.8 * motion.currentSway && swayA.min()! < -0.8 * motion.currentSway)
        #expect(zip(swayA, swayB).contains { abs($0 - $1) > motion.currentSway })
        // Other themes have no current.
        #expect(a.currentSway(at: 3, motion: .jelly) == 0)
    }

    @Test(arguments: [OrbTheme.Motion.jelly, .urchin])
    func longRunsStayBounded(motion: OrbTheme.Motion) {
        // A working session with work every 1.5 s for a minute, then it ends.
        let fluid = OrbFluid(renderLevels: Self.levels, motion: motion)
        let work = stride(from: 0.5, through: 60, by: 1.5).map { $0 }
        var mark = FluidTests.mark(.working, work: work)
        fluid.advance(to: 0, marks: [mark])
        var most = 0.0
        for t in stride(from: 0.1, through: 60, by: 0.1) {
            fluid.advance(to: t, marks: [mark])
            most = max(most, fluid.energy)
            #expect(fluid.towerHeight("a") <= mark.pull * (1 + OrbLook.towerOvershootLimit) + 0.5)
        }
        mark.liveState = .done
        for t in stride(from: 60.1, through: 120, by: 0.5) { fluid.advance(to: t, marks: [mark]) }
        #expect(most.isFinite)
        #expect(fluid.energy < most * 0.05, "energy should die away after the session ends")
    }
}
