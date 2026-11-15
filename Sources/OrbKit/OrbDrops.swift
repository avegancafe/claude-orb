import Foundation
import simd

/// Drops on the liquid: each sends rings spreading out across the sphere from
/// where it lands. A few drop sources take turns; each lands at fixed
/// pseudo-random times and places, so any moment can be drawn without
/// remembering anything.
struct Drop: Equatable {
    /// Where it landed (unit vector).
    var centre: SIMD3<Float>
    /// When it landed, in seconds.
    var time: Double

    /// Seconds since it landed at `now`.
    func age(at now: Double) -> Double { now - time }

    /// Ring radius at `age`, in radians from the centre.
    static func radius(age: Double, speed: Float = OrbLook.dropSpeed) -> Double { Double(speed) * max(age, 0) }

    /// Width of the ring train's envelope at `age`, in radians: it widens as it travels.
    static func width(age: Double) -> Double {
        Double(OrbLook.dropRingWidth) * (1 + Double(OrbLook.dropRingSpread) * max(age, 0))
    }

    /// Ring height at `age`: eased in as the drop lands, fading as it travels.
    static func amplitude(age: Double) -> Double {
        guard age >= 0, age < OrbLook.dropLifetime else { return 0 }
        let easeIn = min(age / OrbLook.dropEaseIn, 1)
        let fadeOut = min((OrbLook.dropLifetime - age) / OrbLook.dropEaseIn, 1)
        let smooth = { (x: Double) in x * x * (3 - 2 * x) }
        return Double(OrbLook.dropAmplitude) * exp(-age / OrbLook.dropDecay) * smooth(easeIn) * smooth(fadeOut)
    }

    /// The two entries the vertex shader reads for this drop at `now`: centre
    /// (xyz) and ring height (w); ring radius (x) and envelope width (y).
    func shaderData(at now: Double, speed: Float = OrbLook.dropSpeed) -> [SIMD4<Float>] {
        let age = age(at: now)
        return [
            SIMD4<Float>(centre, Float(Self.amplitude(age: age))),
            SIMD4<Float>(Float(Self.radius(age: age, speed: speed)), Float(Self.width(age: age)), 0, 0),
        ]
    }

    /// Every drop that landed in `start...end`, from all sources.
    static func landed(from start: Double, to end: Double) -> [Drop] {
        var drops: [Drop] = []
        for source in 0..<OrbLook.dropSourceCount {
            let schedule = KickSchedule(
                interval: OrbLook.dropInterval, irregularity: 0.9, strength: 1,
                seed: 0x0D_0C_5EED &+ UInt64(source) &* 0xA24B_AED4_963E_E407)
            for kick in schedule.kicks(from: start, to: end) {
                var rng = SplitMix64(seed: UInt64(bitPattern: Int64((kick.time * 1000).rounded())) ^ UInt64(source))
                let raw = SIMD3<Float>(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) + [0, 0, 1e-3]
                drops.append(Drop(centre: simd_normalize(raw), time: kick.time))
            }
        }
        return drops.sorted { $0.time < $1.time }
    }

    /// The drops whose rings are still on the surface at `now`.
    static func alive(at now: Double) -> [Drop] {
        Array(landed(from: now - OrbLook.dropLifetime, to: now).suffix(maxAlive))
    }

    /// Most drops alive at once; sizes the per-frame data.
    static var maxAlive: Int {
        OrbLook.dropSourceCount * (Int((OrbLook.dropLifetime / OrbLook.dropInterval).rounded(.up)) + 1)
    }
}
