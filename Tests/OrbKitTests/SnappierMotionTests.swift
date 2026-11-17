import simd
import Testing
@testable import OrbKit

/// The fluid settles about three times faster than it used to (orb-5fw:
/// "all motion in this is too floaty"), in every theme: a tower's snap-back,
/// a click's rings and Jelly's body wobble and chunks. Each is measured
/// against the values the themes had before, kept here as `before`.
///
/// Settle time is how long until the motion stays under a small share of
/// its peak.
struct SnappierMotionTests {
    static let levels = FluidTests.levels

    /// The old values: magnet ω and ζ, wave c, γ and k, and the body's wobble.
    static func before(_ theme: OrbTheme) -> OrbTheme.Motion {
        var m = theme.motion
        switch theme.id {
        case "jelly":
            (m.magnetFrequency, m.magnetDamping) = (4.5, 0.07)
            (m.waveSpeed, m.waveDamping, m.waveStiffness) = (0.38, 0.3, 1.2)
        case "urchin":
            (m.magnetFrequency, m.magnetDamping) = (2.2, 0.75)
            (m.waveSpeed, m.waveDamping, m.waveStiffness) = (0.22, 1.8, 2.5)
        default:
            (m.magnetFrequency, m.magnetDamping) = (6, 0.14)
            (m.waveSpeed, m.waveDamping, m.waveStiffness) = (0.45, 0.9, 2)
        }
        (m.bodyWobbleRate, m.bodyWobbleDecay) = (2.6, 0.6)
        return m
    }

    /// Jelly's chunks' old spring.
    static let chunksBefore: JellyChunks.Style = {
        var s = JellyChunks.Style.standard
        (s.frequency, s.damping) = (6, 0.2)
        return s
    }()

    /// The time after which `samples` (one every `dt`) stay at or under
    /// `share` of their peak magnitude.
    static func settle(_ samples: [Double], dt: Double, share: Double) -> Double {
        let peak = samples.map(abs).max() ?? 0
        let last = samples.lastIndex { abs($0) > share * peak } ?? 0
        return Double(last + 1) * dt
    }

    static func dry(_ motion: OrbTheme.Motion) -> OrbFluid {
        var motion = motion
        motion.raindropStrength = 0
        return OrbFluid(renderLevels: levels, motion: motion)
    }

    /// A session ends: its tower, standing at rest, loses its magnet and
    /// snaps back. Seconds until it stays within 2% of where it stood.
    static func snapBack(_ motion: OrbTheme.Motion, window: Double = 20) -> Double {
        let fluid = dry(motion)
        var mark = FluidTests.mark(.working)
        fluid.advance(to: 0, marks: [mark])
        mark.ended = true
        let dt = 1.0 / 60
        var heights: [Double] = [Double(fluid.towerHeight("a"))]
        for t in stride(from: dt, through: window, by: dt) {
            fluid.advance(to: t, marks: [mark])
            heights.append(Double(fluid.towerHeight("a")))
        }
        return settle(heights, dt: dt, share: 0.02) - dt
    }

    /// A click on the bare ball: its rings' energy, every 0.05 s. Returns
    /// seconds from the ring train's last pulse until the energy stays under
    /// 0.1% of its peak (amplitude about 3%), and from the click itself.
    static func clickRings(_ motion: OrbTheme.Motion, window: Double = 45) -> (afterLastPulse: Double, total: Double) {
        let fluid = dry(motion)
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: FluidTests.anchor, share: 1))
        let dt = 0.05
        var energy: [Double] = []
        for t in stride(from: dt, through: window, by: dt) {
            fluid.advance(to: t, marks: [])
            energy.append(fluid.energy)
        }
        let total = settle(energy, dt: dt, share: 1e-3)
        let lastPulse = OrbFluid.rockPulses(gap: motion.clickPulseGap).map(\.at).max()!
        return (total - lastPulse, total)
    }

    /// Jelly's whole body after a click: seconds until its squash stays
    /// within 2% of its biggest.
    static func bodyWobble(_ motion: OrbTheme.Motion, window: Double = 8) -> Double {
        let fluid = dry(motion)
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: FluidTests.anchor, share: 1))
        let dt = 1.0 / 60
        var squash: [Double] = []
        for t in stride(from: dt, through: window, by: dt) {
            fluid.advance(to: t, marks: [])
            squash.append(Double(ClickBurstTests.squashAmount(fluid.bodySquash())))
        }
        return settle(squash, dt: dt, share: 0.02)
    }

    /// Jelly's chunks shoved by a rock: seconds until every chunk's lag
    /// stays within 2% of the biggest.
    static func chunkSway(_ style: JellyChunks.Style, window: Double = 10) -> Double {
        var chunks = JellyChunks(style: style)
        chunks.advance(to: 0, model: matrix_identity_float4x4)
        let rock = [JellyChunks.Impact(direction: [0, 0, 1], share: 1, time: 0.001)]
        let dt = 1.0 / 60
        var lag: [Double] = []
        for t in stride(from: dt, through: window, by: dt) {
            chunks.advance(to: t, model: matrix_identity_float4x4, impacts: rock)
            lag.append(Double(chunks.lags.map(simd_length).max()!))
        }
        return settle(lag, dt: dt, share: 0.02)
    }

    /// Roughly three times faster: a third of the old time, give or take.
    static let roughlyAThird = 0.25...0.42

    @Test(arguments: OrbTheme.all)
    func towersSnapBackAboutThreeTimesFaster(theme: OrbTheme) {
        let old = Self.snapBack(Self.before(theme)), new = Self.snapBack(theme.motion)
        print("[orb-5fw] \(theme.name) snap-back settles: \(old) s -> \(new) s (×\(new / old))")
        #expect(Self.roughlyAThird.contains(new / old), "\(theme.name): \(old) s -> \(new) s")
    }

    @Test(arguments: OrbTheme.all)
    func clickRingsDieAboutThreeTimesFaster(theme: OrbTheme) {
        let old = Self.clickRings(Self.before(theme)), new = Self.clickRings(theme.motion)
        print("[orb-5fw] \(theme.name) click rings settle after the last pulse: \(old.afterLastPulse) s -> \(new.afterLastPulse) s (×\(new.afterLastPulse / old.afterLastPulse)); from the click: \(old.total) s -> \(new.total) s")
        #expect(Self.roughlyAThird.contains(new.afterLastPulse / old.afterLastPulse),
                "\(theme.name): \(old.afterLastPulse) s -> \(new.afterLastPulse) s")
    }

    @Test func jellyBodyWobbleSettlesAboutThreeTimesFaster() {
        let old = Self.bodyWobble(Self.before(.jelly)), new = Self.bodyWobble(OrbTheme.jelly.motion)
        print("[orb-5fw] Jelly body wobble settles: \(old) s -> \(new) s (×\(new / old))")
        #expect(Self.roughlyAThird.contains(new / old), "\(old) s -> \(new) s")
    }

    @Test func jellyChunksSettleAboutThreeTimesFaster() {
        let old = Self.chunkSway(Self.chunksBefore), new = Self.chunkSway(.standard)
        print("[orb-5fw] Jelly chunks settle: \(old) s -> \(new) s (×\(new / old))")
        #expect(Self.roughlyAThird.contains(new / old), "\(old) s -> \(new) s")
    }

    /// The wave step is explicit at a fixed rate: its fastest mode, ω² =
    /// c²·(4/spacing²)·2 + k, must stay well inside dt·ω < 2.
    @Test(arguments: OrbTheme.all)
    func waveStepStaysStable(theme: OrbTheme) {
        let fluid = OrbFluid(renderLevels: Self.levels, motion: theme.motion)
        let m = theme.motion
        let fastest = (m.waveSpeed * m.waveSpeed * 8 / (fluid.spacing * fluid.spacing) + m.waveStiffness).squareRoot()
        let dt = Float(1 / OrbLook.waveStepRate)
        #expect(dt * fastest < 1.2, "\(theme.name): dt·ω = \(dt * fastest)")
        #expect(dt * m.waveDamping < 0.5, "\(theme.name): dt·γ = \(dt * m.waveDamping)")
    }
}
