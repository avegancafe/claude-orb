import simd
import Testing
@testable import OrbKit

/// A click is a rock dropped in a lake: a crater, a jet springing back out of
/// it, a train of rings, sized by the press; far stronger than a raindrop,
/// and safe to hammer.
struct ClickBurstTests {
    /// The theme's fluid without raindrops.
    static func dry(_ theme: OrbTheme) -> OrbFluid {
        var m = theme.motion
        m.raindropStrength = 0
        return FluidTests.fluid(m)
    }

    /// Ferrofluid's fluid in `model`, without raindrops: the click tests care
    /// about both fluid models, and the theme's motion least of all.
    static func fluid(_ model: FluidModel) -> OrbFluid {
        let fluid = dry(OrbTheme.ferrofluid)
        fluid.model = model
        return fluid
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

    /// The wave height at the click point, every 0.05 s for 2 s after a
    /// press at `share`.
    static func centreSeries(_ theme: OrbTheme, share: Float) -> [Float] {
        let fluid = dry(theme)
        let centre = SIMD3<Float>(0, 0, 1)
        let middle = fluid.points.indices.filter { simd_dot(fluid.points[$0], centre) > cos(0.03) }
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: centre, share: share))
        return (1...40).map { k in
            fluid.advance(to: Double(k) * 0.05, marks: [])
            return middle.reduce(0) { $0 + fluid.height[$1] } / Float(middle.count)
        }
    }

    @Test(arguments: OrbTheme.all)
    func aClickPunchesACraterThenThrowsUpAJet(theme: OrbTheme) {
        let series = Self.centreSeries(theme, share: OrbLook.clickMouseShare)
        let crater = series.min()!, jet = series.max()!
        let craterAt = series.firstIndex(of: crater)!, jetAt = series.firstIndex(of: jet)!
        // Far deeper than a raindrop's surface ever goes, then well above rest.
        #expect(crater < -0.1, "\(theme.name): crater \(crater)")
        #expect(jet > 0.1, "\(theme.name): jet \(jet)")
        #expect(craterAt < jetAt, "\(theme.name): the jet should follow the crater")
    }

    @Test(arguments: OrbTheme.all)
    func aForceClickDropsABiggerRockThanALightPress(theme: OrbTheme) {
        let light = Self.centreSeries(theme, share: OrbLook.clickLightShare)
        let force = Self.centreSeries(theme, share: ClickRipple.share(pressure: 1, stage: 2))
        #expect(force.min()! < 2 * light.min()!, "\(theme.name): craters \(light.min()!) → \(force.min()!)")
        #expect(force.max()! > 2 * light.max()!, "\(theme.name): jets \(light.max()!) → \(force.max()!)")
        #expect(OrbFluid.rockSize(OrbLook.clickLightShare) < OrbFluid.rockSize(1))
        #expect(OrbFluid.rockSize(1) < OrbFluid.rockSize(ClickRipple.share(pressure: 1, stage: 2)))
    }

    static func squashAmount(_ m: simd_float3x3) -> Float {
        let d = m - matrix_identity_float3x3
        return [d.columns.0, d.columns.1, d.columns.2].map { simd_length($0) }.max()!
    }

    // MARK: Clicks beside a tower

    /// The mean surface height within a small cap round `direction`.
    static func height(_ fluid: OrbFluid, _ direction: SIMD3<Float>, _ h: [Float]) -> Float {
        let near = fluid.points.indices.filter { simd_dot(fluid.points[$0], direction) > cos(0.06) }
        return near.reduce(Float(0)) { $0 + h[$1] } / Float(near.count)
    }

    /// The deepest dip and highest rise at `direction` while stepping.
    static func dent(_ fluid: OrbFluid, _ direction: SIMD3<Float>, from: Double, to: Double,
                     marks: [Mark] = []) -> (Float, Float) {
        var lo: Float = 0, hi: Float = 0
        for t in stride(from: from, through: to, by: 0.05) {
            fluid.advance(to: t, marks: marks)
            let v = Self.height(fluid, direction, fluid.renderHeights())
            lo = min(lo, v)
            hi = max(hi, v)
        }
        return (lo, hi)
    }

    /// A click's crater forces the surface in, whatever it was doing: an
    /// impulse into a surface rebounding outwards was cancelled, which made
    /// clicks land as nothing at all.
    @Test func aCraterDrivesTheSurfaceInWhateverItWasDoing() {
        let fluid = Self.fluid(.waves)
        fluid.advance(to: 0, marks: [])
        let n = fluid.points.count
        // The surface at the click, thrown outwards hard — faster than a
        // crater's own push, as a rebounding ring is.
        fluid.setWaves(height: [Float](repeating: 0, count: n), speed: [Float](repeating: 2, count: n))
        fluid.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: OrbLook.clickMouseShare))
        var most: Float = 0
        for k in 1...6 {
            fluid.advance(to: Double(k) * 0.05, marks: [])
            most = min(most, Self.height(fluid, [0, 0, 1], fluid.renderHeights()))
        }
        #expect(most < 0, "the crater should drive the surface in; it went to \(most)")
    }

    /// With the last click still ringing, a new one still dents the drop —
    /// less deep than a fresh one, since the budget is mostly spent, but
    /// never nothing.
    @Test func aClickOnTheTailOfTheLastOneStillPokes() {
        let d = SIMD3<Float>(0, 0, 1)
        let share = OrbLook.clickMouseShare
        let fresh = Self.fluid(.droplet)
        fresh.advance(to: 0, marks: [])
        fresh.poke(ClickRipple.Impulse(direction: d, share: share))
        let fromRest = Self.dent(fresh, d, from: 0.05, to: 0.6).0
        // 1.2 s later, the cadence of someone clicking: the drop is well into
        // the last click's ring-down.
        let second = Self.fluid(.droplet)
        second.advance(to: 0, marks: [])
        second.poke(ClickRipple.Impulse(direction: d, share: share))
        for k in 1...24 { second.advance(to: Double(k) * 0.05, marks: []) }
        let before = Self.height(second, d, second.renderHeights())
        second.poke(ClickRipple.Impulse(direction: d, share: share))
        let after = Self.dent(second, d, from: 1.25, to: 1.8).0 - before
        #expect(fromRest < -0.05, "a click from rest should dent the drop, \(fromRest)")
        #expect(after < 0.25 * fromRest, "the second click poked \(after), a fresh one \(fromRest)")
    }

    @Test func aPushInsideAMarksClearanceSlidesOutToItsEdge() {
        let anchor = simd_normalize(SIMD3<Float>(0.2, 0.1, 0.97))
        let clear = OrbLook.markClearance
        for angle in [Float(0), 0.1, 0.3] {
            let aim = simd_normalize(anchor * cos(angle) + SIMD3(0, 1, 0) * sin(angle))
            let out = OrbFluid.clearOfMarks(aim, anchors: [anchor], clearance: clear)
            let landed = acos(min(max(simd_dot(out, anchor), -1), 1))
            #expect(abs(landed - clear) < 1e-3, "\(angle) rad in landed \(landed) out")
            #expect(simd_dot(out, aim) > 0, "and on the same side of the tower as it aimed")
        }
        // Clear of every mark already: left where it was.
        let free = simd_normalize(SIMD3<Float>(0, 1, 0))
        #expect(OrbFluid.clearOfMarks(free, anchors: [anchor], clearance: clear) == free)
        // Two towers close together: out of both cones.
        let other = simd_normalize(anchor + SIMD3(0.06, 0, 0))
        let out = OrbFluid.clearOfMarks(anchor, anchors: [anchor, other], clearance: clear)
        for a in [anchor, other] {
            #expect(acos(min(max(simd_dot(out, a), -1), 1)) >= clear * 0.999, "\(out) is inside \(a)'s cone")
        }
    }

    /// A click that lands on a tower's ground used to do nothing at all (the
    /// push was dropped). It slides clear and pokes beside the tower instead.
    @Test(arguments: [FluidModel.waves, FluidModel.droplet])
    func aClickOnATowersGroundPokesBesideIt(model: FluidModel) {
        let anchor = simd_normalize(SIMD3<Float>(0.2, 0.1, 0.97))
        let marks = [FluidTests.mark(.working, id: "m", anchor: anchor)]
        let beside = OrbFluid.clearOfMarks(anchor, anchors: [anchor], clearance: OrbLook.markClearance)
        let open = Self.fluid(model)
        open.advance(to: 0, marks: [])
        open.poke(ClickRipple.Impulse(direction: anchor, share: OrbLook.clickMouseShare))
        let openCrater = Self.dent(open, anchor, from: 0.05, to: 2.5).0
        let besideTower = Self.fluid(model)
        besideTower.advance(to: 0, marks: marks)
        besideTower.poke(ClickRipple.Impulse(direction: anchor, share: OrbLook.clickMouseShare))
        let crater = Self.dent(besideTower, beside, from: 0.05, to: 2.5, marks: marks).0
        #expect(openCrater < -0.02, "\(model): a click on open surface should poke, \(openCrater)")
        #expect(crater < 0.5 * openCrater, "\(model): the click beside the tower poked \(crater), open \(openCrater)")
        // The tower's own ground stays where it was.
        let under = Self.dent(besideTower, anchor, from: 0.05, to: 0.15, marks: marks).0
        #expect(under > -0.01, "\(model): the tower's ground moved, \(under)")
    }

    /// A click's crater drives the surface at the push's own strength, and
    /// that is what the cadence reads: a boop that holds on twos, a force
    /// click fast enough for ones.
    @Test(arguments: [FluidModel.waves, FluidModel.droplet])
    func aClicksCraterMovesTheSurfaceFastest(model: FluidModel) {
        let still = Self.fluid(model)
        still.advance(to: 0, marks: [])
        #expect(still.fastestSpeed == 0, "a fluid at rest isn't moving")
        let fluid = Self.fluid(model)
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: OrbLook.clickMouseShare))
        var most: Float = 0
        for k in 1...6 {
            fluid.advance(to: Double(k) * 0.05, marks: [])
            most = max(most, fluid.fastestSpeed)
        }
        let push = OrbLook.clickStrength * OrbLook.clickMouseShare
        #expect(most > 0.5 * push, "\(model): a click should drive the surface at its push, \(most) of \(push)")
        // A force click is faster still: over the cadence's bar for ones,
        // where a mouse click's crater holds on twos.
        let force = Self.fluid(model)
        force.advance(to: 0, marks: [])
        force.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: ClickRipple.share(pressure: 1, stage: 2)))
        var fastest: Float = 0
        for k in 1...6 {
            force.advance(to: Double(k) * 0.05, marks: [])
            fastest = max(fastest, force.fastestSpeed)
        }
        #expect(fastest > OrbLook.celFastMove, "\(model): a force click should go to ones, \(fastest)")
    }

    @Test(arguments: OrbTheme.all)
    func onlyJellyWobblesItsWholeBody(theme: OrbTheme) {
        let fluid = Self.dry(theme)
        fluid.advance(to: 0, marks: [])
        #expect(Self.squashAmount(fluid.bodySquash()) == 0)
        fluid.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: ClickRipple.share(pressure: 1, stage: 2)))
        var most: Float = 0
        for k in 1...30 {
            fluid.advance(to: Double(k) * 0.05, marks: [])
            most = max(most, Self.squashAmount(fluid.bodySquash()))
        }
        if theme.motion.clickBodyWobble > 0 {
            #expect(most > 0.02, "\(theme.name) should wobble: \(most)")
            #expect(most <= 1.5 * OrbLook.bodyWobbleMax + 1e-4)
            fluid.advance(to: 6, marks: [])
            #expect(Self.squashAmount(fluid.bodySquash()) < 0.002, "and settle")
        } else {
            #expect(most == 0, "\(theme.name) shouldn't wobble")
        }
    }
}
