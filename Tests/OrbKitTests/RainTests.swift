import simd
import Testing
@testable import OrbKit

/// Raindrops and the click ripple: impulses into the wave simulation.
struct RainTests {
    // MARK: Raindrops

    @Test func raindropsComeEveryFewSecondsAtIrregularMoments() {
        let rain = Raindrops(interval: OrbLook.raindropInterval)
        let drops = rain.drops(after: 0, through: 3600)
        #expect(drops == rain.drops(after: 0, through: 3600))
        let gaps = zip(drops.dropFirst(), drops).map { $0.time - $1.time }
        // 3 to 8 seconds apart with the defaults...
        for gap in gaps { #expect(gap >= 3 - 1e-9 && gap <= 8 + 1e-9, "gap \(gap)") }
        // ...and not on a beat.
        #expect(gaps.min()! < 3.5 && gaps.max()! > 7.5)
        // Asking for part of the hour gives the same drops there.
        #expect(rain.drops(after: 1000, through: 1100) == drops.filter { $0.time > 1000 && $0.time <= 1100 })
    }

    @Test func raindropsLandAllOverTheOrb() {
        let drops = Raindrops(interval: OrbLook.raindropInterval).drops(after: 0, through: 36_000)
        for drop in drops { #expect(abs(simd_length(drop.direction) - 1) < 1e-4) }
        let mean = drops.reduce(SIMD3<Float>.zero) { $0 + $1.direction } / Float(drops.count)
        #expect(simd_length(mean) < 0.05)
    }

    @Test func aRaindropIsALittlePingNotASplash() {
        // Its energy, against a question's yank on a standing tower.
        let wet = FluidTests.fluid(.standard)
        wet.advance(to: 0, marks: [])
        let drop = Raindrops(interval: OrbLook.raindropInterval).drops(after: 0, through: 20)[0]
        var rain = 0.0
        for t in stride(from: 0.05, through: drop.time + 1, by: 0.05) {
            wet.advance(to: t, marks: [])
            rain = max(rain, wet.energy)
        }
        let fluid = FluidTests.fluid()
        let mark = FluidTests.mark(.working, questions: [1])
        fluid.advance(to: 0, marks: [mark])
        let question = FluidTests.peakEnergy(fluid, from: 0.1, to: 3, marks: [mark])
        #expect(rain > 0)
        #expect(rain < question / 5, "raindrop \(rain), question \(question)")
    }

    @Test func withNoSessionsOnlyRaindropsMoveTheFluidAndItStaysCalm() {
        let fluid = FluidTests.fluid(.standard)
        var most = 0.0, moved = false
        for t in stride(from: 0.0, through: 60, by: 0.25) {
            fluid.advance(to: t, marks: [])
            most = max(most, fluid.energy)
            if fluid.energy > 0 { moved = true }
        }
        #expect(moved)
        for h in fluid.renderHeights() { #expect(abs(h) < OrbLook.waveMaxHeight * 0.5) }
        #expect(most < 5)
    }

    // MARK: Clicks into the fluid

    static func clickEnergy(_ share: Float, at direction: SIMD3<Float>, marks: [Mark] = []) -> Double {
        let fluid = FluidTests.fluid()
        fluid.advance(to: 0, marks: marks)
        fluid.poke(ClickRipple.Impulse(direction: direction, share: share))
        return FluidTests.peakEnergy(fluid, from: 0.1, to: 1.5, marks: marks)
    }

    @Test func aHarderClickMakesABiggerRipple() {
        let soft = Self.clickEnergy(0.3, at: [0, 0, 1])
        let firm = Self.clickEnergy(1, at: [0, 0, 1])
        #expect(soft > 0)
        #expect(firm > 4 * soft)
    }

    @Test func aClickMovesOnlyTheBareSurface() {
        // Right on a tower's ground: the push slides out to the clearance's
        // edge, so it lands beside the tower — the click never does nothing
        // at all — and the tower's own ground stays where it was.
        let mark = FluidTests.mark(.done, ended: false, anchor: [0, 0, 1])
        let away = simd_normalize(SIMD3<Float>(1, 0, 0.2))
        let full = Self.clickEnergy(1, at: away)
        let onTheTower = Self.clickEnergy(1, at: [0, 0, 1], marks: [mark])
        #expect(onTheTower > full * 0.02, "a click on a tower's ground still pokes beside it: \(onTheTower)")
        #expect(onTheTower < full * 0.7, "and softer than open surface: \(onTheTower) of \(full)")
        // Its ground itself stays put: the push never lands inside the
        // clearance.
        let ground = FluidTests.fluid()
        ground.advance(to: 0, marks: [mark])
        ground.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: 1))
        let atAnchor = ground.points.indices.filter { ground.points[$0].z > cos(0.06) }
        #expect(!atAnchor.isEmpty)
        var most: Float = 0
        for t in stride(from: 0.05, through: 0.15, by: 0.05) {
            ground.advance(to: t, marks: [mark])
            most = min(most, atAnchor.reduce(Float(0)) { $0 + ground.height[$1] } / Float(atAnchor.count))
        }
        #expect(most > -0.01, "the tower's ground moved: \(most)")
        // Just beside it: a real ripple, softened by the fade, not a whisper.
        let beside = simd_normalize(SIMD3<Float>(0.2, 0, 1))
        let besideEnergy = Self.clickEnergy(1, at: beside, marks: [mark])
        #expect(besideEnergy > full * 0.05, "beside the tower: \(besideEnergy) of \(full)")
        #expect(besideEnergy < full, "and still softer than open surface")
        // Well away from it, the full ripple.
        #expect(Self.clickEnergy(1, at: away, marks: [mark]) > full * 0.9)
    }

    // MARK: Per theme

    @Test(arguments: OrbTheme.all)
    func everyThemeRainsGentlyAndClicksHarder(theme: OrbTheme) {
        let m = theme.motion
        #expect((3...10).contains(m.raindropInterval))
        #expect(m.raindropStrength > 0)
        // A click's push (its strength over its wider area) outweighs a drop's.
        let drop = m.raindropStrength * OrbLook.raindropRadius * OrbLook.raindropRadius
        let click = m.clickStrength * OrbLook.clickRadius * OrbLook.clickRadius
        #expect(click > 3 * drop)
    }
}

/// The click ripple's press logic: when it fires, how hard, and when it doesn't.
struct ClickRippleTests {
    static let point = SIMD3<Float>(0, 0, 1)

    @Test func pressureMapsToStrengthWithAForceClickBoostAndAMouseFallback() {
        let shares = stride(from: Float(0), through: 1, by: 0.1).map { ClickRipple.share(pressure: $0, stage: 1) }
        for (later, earlier) in zip(shares.dropFirst(), shares) { #expect(later > earlier) }
        #expect(shares.first! == OrbLook.clickLightShare)
        #expect(abs(shares.last! - 1) < 1e-6)
        // A force click (stage 2) is noticeably bigger than the firmest normal press.
        #expect(ClickRipple.share(pressure: 1, stage: 2) >= 1.5 * ClickRipple.share(pressure: 1, stage: 1))
        // A mouse reports no pressure: a fixed medium strength.
        #expect(ClickRipple.share(pressure: nil, stage: 1) == OrbLook.clickMouseShare)
        #expect(OrbLook.clickMouseShare > OrbLook.clickLightShare && OrbLook.clickMouseShare < 1)
    }

    @Test func aClickDropsItsRockOnRelease() {
        var ripple = ClickRipple()
        ripple.pressed(at: Self.point, onTower: false)
        #expect(ripple.released() == ClickRipple.Impulse(direction: Self.point, share: OrbLook.clickMouseShare))
        #expect(ripple.released() == nil)
    }

    @Test func holdingStillStillDropsTheRockOnlyOnRelease() {
        // A press held a whole second drops nothing until it's let go:
        // until then it could still become a drag.
        var ripple = ClickRipple()
        ripple.pressed(at: Self.point, onTower: false)
        ripple.pressureChanged(0.4, stage: 1)
        #expect(ripple.released()?.share == ClickRipple.share(pressure: 0.4, stage: 1))
    }

    @Test func aDragNeverDropsARock() {
        var ripple = ClickRipple()
        ripple.pressed(at: Self.point, onTower: false)
        ripple.pressureChanged(0.7, stage: 1)
        ripple.dragged()
        ripple.pressureChanged(1, stage: 2)
        #expect(ripple.released() == nil)
    }

    @Test func aTowerClickNeverRipples() {
        var ripple = ClickRipple()
        ripple.pressed(at: Self.point, onTower: true)
        #expect(ripple.released() == nil)
    }

    @Test func aClickOffTheBallNeverRipples() {
        var ripple = ClickRipple()
        ripple.pressed(at: nil, onTower: false)
        #expect(ripple.released() == nil)
    }

    @Test func theRockIsAsBigAsTheFirmestThePressGot() {
        var ripple = ClickRipple()
        ripple.pressed(at: Self.point, onTower: false)
        ripple.pressureChanged(0.8, stage: 1)
        ripple.pressureChanged(0.8, stage: 2)
        // Force Touch eases the pressure off on the way up: that doesn't count.
        ripple.pressureChanged(0.1, stage: 1)
        #expect(ripple.released()?.share == ClickRipple.share(pressure: 0.8, stage: 2))
    }
}
