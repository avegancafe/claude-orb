import Foundation
import simd
import Testing
@testable import OrbKit

/// The droplet: Rayleigh's shape modes with Lamb's damping, the body's
/// jitter, and the switch back to the wave grid.
struct DropletTests {
    @Test func eachFluidHasItsOwnSpeedAndTheDropletsTimeStretches() {
        #expect(FluidModel.waves.speed == 1)
        #expect(FluidModel.droplet.speed < 1)
        // Frequency and damping scale together: each swing dies by the same
        // share, it just takes longer.
        let p = OrbDroplet.parameters(for: .standard)
        let ratio = p.gamma / p.omega
        let unscaled = 6 * OrbTheme.Motion.standard.waveSpeed * OrbTheme.Motion.standard.waveSpeed
        let base = (unscaled / 8).squareRoot() * OrbLook.dropletFrequencyScale
        #expect(abs(p.omega - base * FluidModel.droplet.speed) < 1e-5)
        #expect(abs(ratio - (OrbTheme.Motion.standard.waveDamping / 10 * OrbLook.dropletDampingScale) / base) < 1e-5)
    }

    static let levels = FluidTests.levels

    static func fluid(_ motion: OrbTheme.Motion = FluidTests.dry) -> OrbFluid {
        let fluid = OrbFluid(renderLevels: levels, motion: motion)
        fluid.model = .droplet
        return fluid
    }

    /// The first mode of degree `l`.
    static func mode(_ droplet: OrbDroplet, degree l: Int) -> Int {
        droplet.basis.degrees.firstIndex(of: l)!
    }

    // MARK: The basis

    @Test func theHarmonicsAreOrthonormalOnTheGrid() throws {
        let droplet = try #require(Self.fluid().dropletModel)
        let b = droplet.basis
        #expect(b.modeCount == (OrbLook.dropletMaxDegree + 1) * (OrbLook.dropletMaxDegree + 1) - 4)
        #expect(abs(b.weights.reduce(0, +) - 4 * .pi) < 1e-3)
        // A sample of mode pairs: Σ w Y_j Y_k ≈ δ_jk.
        var worst: Float = 0
        for j in stride(from: 0, to: b.modeCount, by: 7) {
            for k in stride(from: j, to: b.modeCount, by: 11) {
                var sum: Float = 0
                for i in 0..<b.pointCount { sum += b.weights[i] * b.values[i * b.modeCount + j] * b.values[i * b.modeCount + k] }
                worst = max(worst, abs(sum - (j == k ? 1 : 0)))
            }
        }
        #expect(worst < 0.02, "worst \(worst)")
    }

    // MARK: Rayleigh and Lamb

    /// Seconds between upward zero crossings of mode `k`, set ringing alone.
    static func period(_ droplet: OrbDroplet, mode k: Int, motion: OrbTheme.Motion, seconds: Double) -> Double {
        droplet.reset()
        droplet.setMode(k, amplitude: 0.01, velocity: 0)
        let none = [Float](repeating: 0, count: droplet.basis.pointCount)
        let dt = Float(1 / OrbLook.waveStepRate)
        var crossings: [Double] = []
        var last = droplet.amplitude[k]
        var t = 0.0
        while t < seconds {
            droplet.step(dt: dt, time: t, motion: motion, force: none)
            t += Double(dt)
            let a = droplet.amplitude[k]
            if last < 0, a >= 0 { crossings.append(t - Double(dt) * Double(a / (a - last))) }
            last = a
        }
        return (crossings.last! - crossings.first!) / Double(crossings.count - 1)
    }

    @Test func modesRingAtRayleighRatios() throws {
        var undamped = OrbTheme.Motion.standard
        undamped.waveDamping = 0
        let droplet = try #require(Self.fluid(undamped).dropletModel)
        let p2 = Self.period(droplet, mode: Self.mode(droplet, degree: 2), motion: undamped, seconds: 20)
        let p3 = Self.period(droplet, mode: Self.mode(droplet, degree: 3), motion: undamped, seconds: 20)
        let p5 = Self.period(droplet, mode: Self.mode(droplet, degree: 5), motion: undamped, seconds: 10)
        // ω_l² ∝ l(l−1)(l+2): ω₃/ω₂ = √(3·2·5 / 2·1·4), ω₅/ω₂ = √(5·4·7 / 8).
        #expect(abs(p2 / p3 - (30.0 / 8).squareRoot()) < 0.01)
        #expect(abs(p2 / p5 - (140.0 / 8).squareRoot()) < 0.02)
        // And l = 2's frequency is the one the theme asks for.
        let params = OrbDroplet.parameters(for: undamped)
        #expect(abs(2 * .pi / p2 - Double(params.frequencySquared(2).squareRoot())) < 0.01)
    }

    @Test func dampingGrowsAsLambSays() {
        let params = OrbDroplet.parameters(for: .standard)
        let dt = 1 / OrbLook.waveStepRate
        // The step's determinant is exp(−2γ dt), whatever the damping regime.
        func rate(_ l: Int) -> Double {
            let p = OrbDroplet.propagator(
                omegaSquared: Double(params.frequencySquared(l)), damping: Double(params.damping(l)), dt: dt)
            return -log(Double(simd_determinant(p))) / (2 * dt)
        }
        for l in 3...OrbLook.dropletMaxDegree {
            let expected = Double((l - 1) * (2 * l + 1)) / 5
            #expect(abs(rate(l) / rate(2) - expected) < 0.02 * expected, "l = \(l)")
        }
    }

    @Test func fineDetailDiesFarFasterThanTheSquash() throws {
        let motion = OrbTheme.Motion.standard
        let droplet = try #require(Self.fluid(motion).dropletModel)
        let params = OrbDroplet.parameters(for: motion)
        let none = [Float](repeating: 0, count: droplet.basis.pointCount)
        // Each mode's energy left after half a second, from the same start.
        func left(_ l: Int) -> Float {
            droplet.reset()
            let k = Self.mode(droplet, degree: l)
            droplet.setMode(k, amplitude: 0, velocity: 0.1)
            for s in 0..<30 { droplet.step(dt: 1 / 60, time: Double(s) / 60, motion: motion, force: none) }
            let a = droplet.amplitude[k], v = droplet.velocity[k]
            return (v * v + params.frequencySquared(l) * a * a) / (0.1 * 0.1)
        }
        let squash = left(2), fine = left(10)
        #expect(squash > 0.15, "l = 2 keeps \(squash)")
        #expect(fine < squash * 1e-3, "l = 10 keeps \(fine), l = 2 \(squash)")
    }

    @Test func thePropagatorIsExactInEveryRegime() {
        // Against a fine Euler integration, under, near critical and overdamped.
        for (w2, g) in [(40.0, 1.0), (100.0, 10.0), (100.0, 10.000001), (100.0, 40.0)] {
            let p = OrbDroplet.propagator(omegaSquared: w2, damping: g, dt: 1 / 60)
            var x = 1.0, v = 0.5
            let h = 1e-6
            for _ in 0..<Int((1.0 / 60) / h) {
                v += h * (-w2 * x - 2 * g * v)
                x += h * v
            }
            let x1 = Double(p[0][0] * 1 + p[1][0] * 0.5), v1 = Double(p[0][1] * 1 + p[1][1] * 0.5)
            #expect(abs(x1 - x) < 1e-3 && abs(v1 - v) < 1e-2, "ω² \(w2), γ \(g): \(x1) vs \(x), \(v1) vs \(v)")
        }
    }

    // MARK: Driven by the orb

    /// Mean and rms of the raw (unlimited) surface height over the sphere.
    static func meanAndRMS(_ droplet: OrbDroplet) -> (mean: Float, rms: Float) {
        var h = [Float](repeating: 0, count: droplet.basis.pointCount)
        droplet.heights(into: &h)
        var mean: Float = 0, square: Float = 0
        for i in h.indices {
            mean += droplet.basis.weights[i] * h[i]
            square += droplet.basis.weights[i] * h[i] * h[i]
        }
        return (mean / (4 * .pi), (square / (4 * .pi)).squareRoot())
    }

    @Test func clicksAndRaindropsKeepTheVolume() throws {
        let fluid = Self.fluid(.standard)
        fluid.advance(to: 0, marks: [])
        let droplet = try #require(fluid.dropletModel)
        var rng = SplitMix64(seed: 7)
        var biggest: Float = 0
        for k in 0..<10 {
            let d = simd_normalize(SIMD3<Float>(rng.nextSigned(), rng.nextSigned(), 1))
            fluid.poke(ClickRipple.Impulse(direction: d, share: 1))
            for t in stride(from: Double(k) + 0.1, through: Double(k) + 1, by: 0.1) {
                fluid.advance(to: t, marks: [])
                let m = Self.meanAndRMS(droplet)
                biggest = max(biggest, m.rms)
                #expect(abs(m.mean) < 0.02 * max(m.rms, 1e-6) + 1e-7, "mean \(m.mean), rms \(m.rms)")
            }
        }
        #expect(biggest > 1e-3, "the clicks moved it")
    }

    @Test func aClickJostlesTheBodyAndItComesBack() {
        let fluid = Self.fluid()
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: simd_normalize([0.6, 0.2, 0.77]), share: 1))
        var most: Float = 0
        for t in stride(from: 0.05, through: 2, by: 0.05) {
            fluid.advance(to: t, marks: [])
            most = max(most, simd_length(fluid.bodyOffset()))
        }
        #expect(most > 1e-3, "the body moved \(most)")
        #expect(most <= OrbLook.dropletMaxOffset)
        for t in stride(from: 2.5, through: 15, by: 0.5) { fluid.advance(to: t, marks: []) }
        #expect(simd_length(fluid.bodyOffset()) < most * 0.02, "back to the middle")
    }

    @Test func aPushDownMovesTheBodyAwayFromIt() {
        let fluid = Self.fluid()
        fluid.advance(to: 0, marks: [])
        let at = simd_normalize(SIMD3<Float>(0.6, 0.2, 0.77))
        fluid.poke(ClickRipple.Impulse(direction: at, share: 1))
        fluid.advance(to: 0.1, marks: [])
        #expect(simd_dot(fluid.bodyOffset(), at) < 0)
    }

    @Test func towersDriveTheDroplet() {
        let fluid = Self.fluid()
        let mark = FluidTests.mark(.working, questions: [1])
        fluid.advance(to: 0, marks: [mark])
        var most = 0.0
        for t in stride(from: 0.1, through: 3, by: 0.1) {
            fluid.advance(to: t, marks: [mark])
            most = max(most, fluid.energy)
        }
        #expect(most > 0, "a question's yank sets it wobbling")
        // Then it ends and the whole thing settles.
        let done = FluidTests.mark(.done)
        for t in stride(from: 3.25, through: 40, by: 0.25) { fluid.advance(to: t, marks: [done]) }
        #expect(fluid.energy < most * 1e-3)
    }

    @Test func heavyClickingStaysBounded() {
        let fluid = Self.fluid(.standard)
        fluid.advance(to: 0, marks: [])
        var rng = SplitMix64(seed: 7)
        var most = 0.0
        // Ten clicks a second, full force, for twenty seconds.
        for s in 1...200 {
            let d = simd_normalize(SIMD3<Float>(rng.nextSigned(), rng.nextSigned(),
                                                rng.nextSigned()) + [0, 0, 1e-3])
            fluid.poke(ClickRipple.Impulse(direction: d, share: 1.5))
            fluid.advance(to: Double(s) / 10, marks: [])
            #expect(fluid.energy.isFinite)
            most = max(most, fluid.energy)
        }
        let cap = OrbLook.dropletMaxSpeed * OrbLook.dropletMaxSpeed * 4 * .pi
        #expect(most < Double(cap) * 4, "energy \(most)")
        for h in fluid.renderHeights() { #expect(abs(h) <= OrbLook.dropletMaxHeight) }
        #expect(simd_length(fluid.bodyOffset()) <= OrbLook.dropletMaxOffset)
        for t in stride(from: 20.5, through: 60, by: 0.5) { fluid.advance(to: t, marks: []) }
        #expect(fluid.energy < most * 1e-3, "it settles: \(fluid.energy)")
    }

    @Test func withNothingHappeningItStaysStillUnlessItJitters() {
        let still = Self.fluid()
        for t in stride(from: 0.0, through: 5, by: 0.5) { still.advance(to: t, marks: []) }
        #expect(still.energy == 0)
        #expect(still.renderHeights().allSatisfy { $0 == 0 })
        #expect(still.bodyOffset() == .zero)

        let trembling = Self.fluid()
        trembling.idleJitter = 0.05
        for t in stride(from: 0.0, through: 5, by: 0.5) { trembling.advance(to: t, marks: []) }
        #expect(trembling.energy > 0)
        #expect(simd_length(trembling.bodyOffset()) > 0)
        // The same time, the same tremble: renders repeat.
        let again = Self.fluid()
        again.idleJitter = 0.05
        for t in stride(from: 0.0, through: 5, by: 0.5) { again.advance(to: t, marks: []) }
        #expect(again.renderHeights() == trembling.renderHeights())
    }

    @Test func themesKeepTheirCharacter() {
        let ferro = OrbDroplet.parameters(for: OrbTheme.ferrofluid.motion)
        let jelly = OrbDroplet.parameters(for: OrbTheme.jelly.motion)
        let urchin = OrbDroplet.parameters(for: OrbTheme.urchin.motion)
        // Jelly rings longest (least damping per cycle); Sea urchin is heaviest.
        func q(_ p: OrbDroplet.Parameters) -> Float { p.frequencySquared(2).squareRoot() / p.damping(2) }
        #expect(q(jelly) > q(ferro))
        #expect(q(urchin) < q(ferro))
        #expect(urchin.damping(2) > ferro.damping(2))
        // Sea urchin is slow, Jelly a little slower than Ferrofluid; its body too.
        func w(_ p: OrbDroplet.Parameters) -> Float { p.frequencySquared(2).squareRoot() }
        #expect(w(urchin) < 0.7 * w(ferro))
        #expect(w(jelly) < w(ferro))
        #expect(urchin.bodyFrequency < ferro.bodyFrequency)
    }

    @Test func aDropletDoesntSquashOnTopOfItsOwnModes() {
        let fluid = Self.fluid(OrbTheme.jelly.motion)
        fluid.advance(to: 0, marks: [])
        fluid.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: 1))
        fluid.advance(to: 0.2, marks: [])
        #expect(fluid.bodySquash() == matrix_identity_float3x3)
        #expect(!fluid.recentImpacts.isEmpty, "Jelly's chunks still feel the rock")
    }

    // MARK: The switch

    @Test func theSwitchRoundTrips() {
        #expect(FluidModel(stored: nil) == .droplet)
        #expect(FluidModel(stored: "nonsense") == .droplet)
        for model in FluidModel.allCases { #expect(FluidModel(stored: model.rawValue) == model) }
        let defaults = UserDefaults(suiteName: "orb.droplet-tests")!
        defaults.removePersistentDomain(forName: "orb.droplet-tests")
        defaults.set(FluidModel.waves.rawValue, forKey: "orb.fluid")
        #expect(FluidModel(stored: defaults.string(forKey: "orb.fluid")) == .waves)
        defaults.removePersistentDomain(forName: "orb.droplet-tests")
    }

    @Test func switchingBackGivesTheWaveGridExactly() {
        // A fluid that has been a droplet, then switched back, moves exactly
        // as one that was always the wave grid.
        let mark = FluidTests.mark(.working, questions: [1.5])
        let always = FluidTests.fluid()
        let switched = Self.fluid()
        for fluid in [always, switched] { fluid.advance(to: 0, marks: [mark]) }
        switched.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: 1))
        for t in stride(from: 0.1, through: 1, by: 0.1) { switched.advance(to: t, marks: [mark]) }
        switched.model = .waves
        switched.restart()
        always.restart()
        for s in 0...30 {
            let t = 10 + Double(s) / 10
            always.advance(to: t, marks: [mark])
            switched.advance(to: t, marks: [mark])
            if s == 10 {
                always.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: 1))
                switched.poke(ClickRipple.Impulse(direction: [0, 0, 1], share: 1))
            }
        }
        #expect(always.energy > 0)
        #expect(switched.energy == always.energy)
        #expect(switched.renderHeights() == always.renderHeights())
        #expect(switched.towerHeight("a") == always.towerHeight("a"))
        #expect(switched.bodyOffset() == .zero)
    }
}
