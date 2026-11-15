import simd
import Testing
@testable import OrbKit

/// A click is a burst: three pulses at one spot, each sending out its own
/// ring, far stronger than a raindrop, and safe to hammer.
struct ClickBurstTests {
    /// The theme's fluid without raindrops.
    static func dry(_ theme: OrbTheme) -> OrbFluid {
        var m = theme.motion
        m.raindropStrength = 0
        return FluidTests.fluid(m)
    }

    /// The most wave energy a raindrop gives the theme's fluid.
    static func raindropEnergy(_ theme: OrbTheme) -> Double {
        let fluid = FluidTests.fluid(theme.motion)
        fluid.advance(to: 0, marks: [])
        let drop = Raindrops(interval: theme.motion.raindropInterval).drops(after: 0, through: 60)[0]
        var most = 0.0
        for t in stride(from: 0.05, through: drop.time + 2, by: 0.05) {
            fluid.advance(to: t, marks: [])
            if t >= drop.time { most = max(most, fluid.energy) }
        }
        return most
    }

    /// The most wave energy a click at `share` gives the theme's fluid, over its whole burst.
    static func clickEnergy(_ theme: OrbTheme, share: Float) -> Double {
        let fluid = dry(theme)
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: share))
        return FluidTests.peakEnergy(fluid, from: 0.1, to: 3.5, marks: [])
    }

    @Test(arguments: OrbTheme.all)
    func evenTheLightestClickOutweighsARaindrop(theme: OrbTheme) {
        let rain = Self.raindropEnergy(theme)
        let click = Self.clickEnergy(theme, share: OrbLook.clickLightShare)
        #expect(rain > 0)
        #expect(click >= 4 * rain, "\(theme.name): lightest click \(click), raindrop \(rain)")
    }

    /// The wave height, averaged round a ring `angle` radians from `centre`,
    /// every `step` seconds for `duration` seconds after a click there.
    static func ringSeries(_ theme: OrbTheme, angle: Float, duration: Double = 4, step: Double = 0.04) -> [Float] {
        let fluid = dry(theme)
        let centre = SIMD3<Float>(0, 0, 1)
        let ring = fluid.points.indices.filter { abs(acos(min(max(simd_dot(fluid.points[$0], centre), -1), 1)) - angle) < 0.02 }
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: centre, share: 1))
        return stride(from: step, through: duration, by: step).map { t in
            fluid.advance(to: t, marks: [])
            return ring.reduce(0) { $0 + fluid.height[$1] } / Float(ring.count)
        }
    }

    /// Troughs passing in `series`: dips at least a tenth as deep as the
    /// deepest, each rising back at least a quarter of its own depth before
    /// the next.
    static func troughs(_ series: [Float]) -> Int {
        let deepest = -(series.min() ?? 0)
        guard deepest > 0 else { return 0 }
        var count = 0
        var low: Float = .infinity, highSince: Float = -.infinity, armed = true
        for h in series {
            if armed {
                low = min(low, h)
                if h > low + 0.25 * abs(low), low < -0.1 * deepest {
                    count += 1
                    armed = false
                    highSince = h
                }
            } else {
                highSince = max(highSince, h)
                if h < highSince - 0.05 * deepest { armed = true; low = h }
            }
        }
        return count
    }

    @Test(arguments: OrbTheme.all)
    func aClickSendsOutThreeRings(theme: OrbTheme) {
        // Watched a little way out, where the click's own dent has passed:
        // three troughs go by, not one.
        let series = Self.ringSeries(theme, angle: 0.35, duration: 3 * theme.motion.clickPulseGap + 2)
        #expect(Self.troughs(series) == 3,
                "\(theme.name): \(series.map { String(format: "%+.3f", $0) }.joined(separator: " "))")
    }

    @Test(arguments: OrbTheme.all)
    func theBurstLandsOnCelsPoses(theme: OrbTheme) {
        // Every theme's gap is whole animation steps, so stepped on twos
        // each pulse lands on a pose.
        let poses = theme.motion.clickPulseGap * OrbLook.animationStepRate
        #expect(abs(poses - poses.rounded()) < 1e-9 && poses >= 1)
        #expect(OrbLook.clickPulses.count == 3)
        #expect(OrbLook.clickPulses == OrbLook.clickPulses.sorted(by: >))
    }

    @Test(arguments: OrbTheme.all)
    func hammeringForceClicksStaysBounded(theme: OrbTheme) {
        // Ten force clicks a second for 20 s, on one spot and just beside it.
        let force = ClickRipple.share(pressure: 1, stage: 2)
        let fluid = Self.dry(theme)
        fluid.advance(to: 0, marks: [])
        var early = 0.0, late = 0.0
        for k in 0..<200 {
            let t = Double(k) * 0.1
            let spot = simd_normalize(SIMD3<Float>(0.05 * Float(k % 3), 0, 1))
            fluid.poke(ClickRipple.Impulse(direction: spot, share: force))
            fluid.advance(to: t + 0.05, marks: [])
            if t >= 5 && t < 10 { early = max(early, fluid.energy) }
            if t >= 15 { late = max(late, fluid.energy) }
        }
        // It levels off rather than climbing...
        #expect(late.isFinite && early > 0)
        #expect(late < 1.3 * early, "\(theme.name): energy still climbing, \(early) then \(late)")
        for h in fluid.height { #expect(h.isFinite) }
        for h in fluid.renderHeights() { #expect(abs(h) <= OrbLook.waveMaxHeight) }
        // ...and settles once the clicking stops.
        for t in stride(from: 20.25, through: 50, by: 0.25) { fluid.advance(to: t, marks: []) }
        #expect(fluid.energy < late * 0.01)
    }
}
