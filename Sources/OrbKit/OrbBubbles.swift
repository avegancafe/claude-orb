import Foundation
import simd

/// Sea urchin's bubbles: small air bubbles that rise from a working
/// session's foot, as if it breathes out while it works.
///
/// Each bubble is a function of time alone (no state): working towers let one
/// go every `bubbleInterval` seconds or so, jittered per session. Once free it
/// rises under buoyancy against drag, so it speeds up and settles at a
/// terminal speed, wobbling side to side as real bubbles do. They're drawn on
/// the orb's body only, so a bubble pops as it rises past the silhouette.
///
/// Bubbles are rendered highlights (paper with an ink ring), not a second
/// body colour.
public struct Bubbles: Equatable, Sendable {
    /// Seconds between bubbles from one working tower, on average.
    public var interval: Double
    /// How irregular that is, 0...1 of the interval.
    public var irregularity: Double
    /// How long a bubble is tracked; one that hasn't popped by then fades.
    public var lifetime: Double
    /// Terminal rise speed, in view heights per second.
    public var terminalSpeed: Float
    /// Drag's time constant: how long a bubble takes to reach most of its
    /// terminal speed, in seconds.
    public var dragTime: Float
    /// Side-to-side wobble, in view heights, and its frequency (Hz).
    public var wobble: Float
    public var wobbleRate: Float
    /// Radius when released, in view heights; it grows as it rises
    /// (the pressure drops) by this share over its lifetime.
    public var radius: Float
    public var growth: Float
    /// How far round the orb a foot may face away from the viewer and still
    /// be seen to release bubbles (the view-space z of the anchor).
    public var minFacing: Float

    /// At most this many bubbles are drawn.
    public static let maxDrawn = 24

    /// One bubble in the view: centre (x right, y down, in view heights from
    /// the top-left corner) and radius, both in view heights; and its age.
    public struct Bubble: Equatable, Sendable {
        public var centre: SIMD2<Float>
        public var radius: Float
        public var age: Double
    }

    /// Height risen after `age` seconds, from rest, under buoyancy with
    /// linear drag: v(t) = v∞(1 − e^(−t/τ)).
    func rise(age: Float) -> Float {
        guard age > 0 else { return 0 }
        return terminalSpeed * (age - dragTime * (1 - exp(-age / dragTime)))
    }

    /// The bubbles alive at `time` from `marks`' working towers.
    /// - Parameters:
    ///   - model: object space to view space (+z towards the viewer).
    ///   - projection: view space to clip space (orthographic).
    ///   - aspect: view width / height.
    public func bubbles(
        marks: [Mark], at time: Double, model: simd_float4x4, projection: simd_float4x4, aspect: Float
    ) -> [Bubble] {
        var out: [Bubble] = []
        for mark in marks where mark.liveState == .working {
            let view = model * SIMD4<Float>(mark.anchor, 1)
            let clip = projection * view  // orthographic: w stays 1
            let facing = view.z
            let foot = SIMD2<Float>((clip.x * 0.5 + 0.5) * aspect, 0.5 - clip.y * 0.5)
            let seed = UInt64(bitPattern: Int64(mark.sessionID.hashValueStable))
            let first = Int(((time - lifetime) / interval).rounded(.down)) - 1
            let last = Int((time / interval).rounded(.up)) + 1
            for k in first...last {
                let jitter = Self.unit(seed, UInt64(bitPattern: Int64(k))) * irregularity * interval
                let born = Double(k) * interval + jitter
                let age = time - born
                guard age >= 0, age < lifetime else { continue }
                guard Self.footFacing(facing, min: minFacing) else { continue }
                let phase = Float(Self.unit(seed ^ 0x9E37_79B9, UInt64(bitPattern: Int64(k)))) * 2 * .pi
                let a = Float(age)
                let ease = min(1, a / 0.6)  // the wobble builds as it leaves the foot
                let x = foot.x + wobble * ease * sin(2 * .pi * wobbleRate * a + phase)
                let y = foot.y - rise(age: a)
                let r = radius * (1 + growth * Float(age / lifetime))
                out.append(Bubble(centre: [x, y], radius: r, age: age))
            }
        }
        return Array(out.sorted { $0.age < $1.age }.prefix(Self.maxDrawn))
    }

    static func footFacing(_ facing: Float, min: Float) -> Bool { facing >= min }

    /// A fixed pseudo-random value in 0..<1 for (seed, k).
    static func unit(_ seed: UInt64, _ k: UInt64) -> Double {
        var x = seed &+ k &* 0x9E37_79B9_7F4A_7C15
        x = (x ^ (x >> 30)) &* 0xBF58_476D_1CE4_E5B9
        x = (x ^ (x >> 27)) &* 0x94D0_49BB_1331_11EB
        x ^= x >> 31
        return Double(x >> 11) / Double(1 << 53)
    }

    /// The shader's data: one entry per bubble, centre (xy) and radius (z).
    static func shaderData(_ bubbles: [Bubble]) -> [SIMD4<Float>] {
        bubbles.map { SIMD4<Float>($0.centre.x, $0.centre.y, $0.radius, 0) }
    }
}

extension String {
    /// FNV-1a: stable across launches, unlike `hashValue`.
    var hashValueStable: Int {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        for b in utf8 { h = (h ^ UInt64(b)) &* 0x100_0000_01b3 }
        return Int(bitPattern: UInt(h))
    }
}
