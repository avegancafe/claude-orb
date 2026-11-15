import Foundation

/// A damped spring, as if a magnet above pulled the liquid up and let it
/// bounce. Linear, so the bounces from several kicks just add up.
public struct Spring: Equatable, Sendable {
    /// Natural angular frequency ω, in radians per second.
    public var frequency: Double
    /// Damping ratio ζ: 0 rings forever, 1 settles without bouncing.
    public var damping: Double

    public init(frequency: Double, damping: Double) {
        self.frequency = frequency
        self.damping = min(max(damping, 0.001), 0.99)
    }

    /// Displacement `elapsed` seconds after a unit kick: e^(−ζωt)·sin(ω_d·t).
    /// Zero before the kick and at the moment of it, so a new kick never makes
    /// the surface jump, it only sets it moving.
    public func response(after elapsed: Double) -> Double {
        guard elapsed > 0 else { return 0 }
        let ringing = frequency * (1 - damping * damping).squareRoot()
        return exp(-damping * frequency * elapsed) * sin(ringing * elapsed)
    }

    /// How long a kick takes to ring down to 1% of its size.
    public var ringDownTime: Double { log(100) / (damping * frequency) }

    /// The summed bounce at `time` from `kicks`, softly limited to ±`limit`
    /// so a pile-up of kicks can never throw the surface past its bounds.
    public func displacement(at time: Double, kicks: [Kick], limit: Double) -> Double {
        let raw = kicks.reduce(0) { $0 + $1.strength * response(after: time - $1.time) }
        return limit * tanh(raw / limit)
    }
}

/// One kick to a spring: when, and how hard.
public struct Kick: Equatable, Sendable {
    public var time: Double
    public var strength: Double

    public init(time: Double, strength: Double) {
        self.time = time
        self.strength = strength
    }
}

/// Kicks at irregular but fixed times: one per `interval`-long slot, at a
/// random point in it, with a random strength. The same seed always gives
/// the same kicks, and any stretch of time can be asked for, so nothing has
/// to be remembered from frame to frame.
public struct KickSchedule: Equatable, Sendable {
    public var interval: Double
    /// How far a kick may wander within its slot, 0 (on the beat) ... 1 (anywhere).
    public var irregularity: Double
    /// The strongest kick; each is between half of this and all of it.
    public var strength: Double
    public var seed: UInt64

    public init(interval: Double, irregularity: Double, strength: Double, seed: UInt64) {
        self.interval = interval
        self.irregularity = irregularity
        self.strength = strength
        self.seed = seed
    }

    /// Every kick with a time in `start...end`.
    public func kicks(from start: Double, to end: Double) -> [Kick] {
        guard interval > 0, end >= start else { return [] }
        let first = Int((start / interval).rounded(.down)) - 1
        let last = Int((end / interval).rounded(.down))
        return (first...last).compactMap { slot in
            var rng = SplitMix64(seed: seed ^ (UInt64(bitPattern: Int64(slot)) &* 0x9E37_79B9_7F4A_7C15))
            let wander = Double(rng.nextSigned()) * 0.5 * irregularity
            let time = (Double(slot) + 0.5 + wander) * interval
            let size = 0.75 + 0.25 * Double(rng.nextSigned())
            guard time >= start, time <= end else { return nil }
            return Kick(time: time, strength: strength * size)
        }
    }
}
