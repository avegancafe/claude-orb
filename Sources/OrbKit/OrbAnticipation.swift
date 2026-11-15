import Foundation
import simd

/// Anticipation: while any session is waiting on the user, the whole orb
/// trembles slightly, an irregular, quick shiver, as if it can't wait for an
/// answer. It grows a little with the number of waiting sessions and how long
/// they've waited, eases in over about a second and settles once nobody is
/// waiting.
///
/// It's a body shake, not surface waves: it moves the model transform (a few
/// hundredths of the radius of jitter, a fraction of a degree of turn and a
/// faint squash), never the fluid. The window stays put; pins ride along.
public struct Anticipation: Equatable, Sendable {
    /// How a theme trembles.
    public struct Style: Equatable, Sendable {
        /// The jitter at full strength, as a share of the orb's radius.
        public var amplitude: Float
        /// How fast it jitters: the noise's rate, in Hz.
        public var rate: Float
        /// The micro-turn at full strength, in radians.
        public var rotation: Float
        /// The squash at full strength (a share of the radius, along the
        /// view's vertical, the rest bulging to keep the volume).
        public var squash: Float

        public init(amplitude: Float, rate: Float, rotation: Float, squash: Float) {
            self.amplitude = amplitude
            self.rate = rate
            self.rotation = rotation
            self.squash = squash
        }

        /// Ferrofluid, Cel and J2 Navy: a quick, small shiver.
        public static let standard = Style(
            amplitude: OrbLook.anticipationAmplitude, rate: OrbLook.anticipationRate,
            rotation: OrbLook.anticipationRotation, squash: OrbLook.anticipationSquash)

        /// Jelly: a slower, wobblier quiver, more squash than shift.
        public static let jelly = Style(
            amplitude: OrbLook.anticipationAmplitude * 1.2, rate: OrbLook.anticipationRate * 0.6,
            rotation: OrbLook.anticipationRotation * 0.8, squash: OrbLook.anticipationSquash * 3)

        /// Sea urchin: slow and muffled, as if underwater.
        public static let urchin = Style(
            amplitude: OrbLook.anticipationAmplitude * 0.6, rate: OrbLook.anticipationRate * 0.35,
            rotation: OrbLook.anticipationRotation * 0.6, squash: OrbLook.anticipationSquash * 0.5)
    }

    /// How strong the trembling is now, 0 (still) to `OrbLook.anticipationMaxLevel`.
    public private(set) var level: Float = 0
    /// The clock time it was last advanced to; nil before the first frame.
    public private(set) var time: Double?

    public init() {}

    /// How strong the trembling wants to be with these marks at `time` (on
    /// the marks' clock): 0 with nobody waiting; 1 for one session that has
    /// just started waiting, a little more for each other waiting session and
    /// as the longest wait drags on, never past `anticipationMaxLevel`.
    public static func target(marks: [Mark], at time: Double) -> Float {
        let waiting = marks.filter { $0.liveState == .waiting && !$0.ended }
        guard !waiting.isEmpty else { return 0 }
        let longest = waiting.map { max(time - ($0.waitingSince ?? time), 0) }.max() ?? 0
        let more = OrbLook.anticipationPerSession * Float(waiting.count - 1)
        let longer = OrbLook.anticipationForWait * Float(min(longest / OrbLook.anticipationFullWait, 1))
        return min(1 + more + longer, OrbLook.anticipationMaxLevel)
    }

    /// Eases the level towards the marks' target at `time`: in over about a
    /// second (`anticipationEaseIn`), out a little slower. Going back in time,
    /// or a gap over `waveMaxCatchUp`, eases from wherever it was as if one
    /// frame had passed, so it never jumps.
    public mutating func advance(to time: Double, marks: [Mark]) {
        let goal = Self.target(marks: marks, at: time)
        let elapsed = self.time.map { time - $0 } ?? 0
        let dt = elapsed > 0 && elapsed <= OrbLook.waveMaxCatchUp ? elapsed : 1.0 / 60
        let tau = goal > level ? OrbLook.anticipationEaseIn : OrbLook.anticipationEaseOut
        if self.time == nil || time != self.time {
            level += (goal - level) * Float(1 - exp(-dt / tau))
            if goal == 0, level < 1e-4 { level = 0 }
        }
        self.time = time
    }

    /// The tremble at `time` as a view-space transform, applied after the
    /// spin: identity while the level is 0.
    public func transform(at time: Double, style: Style) -> simd_float4x4 {
        guard level > 0 else { return matrix_identity_float4x4 }
        let t = time.truncatingRemainder(dividingBy: 3600) * Double(style.rate)
        let k = level
        let shift: Float = style.amplitude * k
        let tilt: Float = style.rotation * k
        let offset: SIMD3<Float> = shift * SIMD3<Float>(Self.noise(t, 1), Self.noise(t, 2), Self.noise(t, 3))
        let turn: SIMD3<Float> = tilt * SIMD3<Float>(Self.noise(t, 4), Self.noise(t, 5), Self.noise(t, 6))
        let squash = Self.noise(t * 0.7, 7) * style.squash * k

        var m = matrix_identity_float4x4
        m.columns.3 = SIMD4(offset, 1)
        let rotation = simd_float4x4(simd_quatf(angle: simd_length(turn), axis: simd_length(turn) > 0 ? simd_normalize(turn) : [0, 1, 0]))
        let scale = simd_float4x4(diagonal: [1 - squash / 2, 1 + squash, 1 - squash / 2, 1])
        return m * rotation * scale
    }

    /// Smooth value noise in -1...1, one octave plus a quicker half, from
    /// seeded lattice values: irregular, never a clean sine.
    static func noise(_ t: Double, _ seed: UInt64) -> Float {
        func lattice(_ i: Int64) -> Float {
            var rng = SplitMix64(seed: seed &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: i))
            return rng.nextSigned()
        }
        func octave(_ x: Double) -> Float {
            let i = Int64(x.rounded(.down))
            let f = Float(x - Double(i))
            let u = f * f * (3 - 2 * f)
            return lattice(i) + (lattice(i + 1) - lattice(i)) * u
        }
        return (octave(t) + 0.5 * octave(t * 2.3 + 17)) / 1.5
    }
}
