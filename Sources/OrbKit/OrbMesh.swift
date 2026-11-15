import Foundation
import simd

/// Geometry the orb is built from. The vertex shader displaces these unit
/// directions into spikes and warble.
public enum OrbMesh {
    /// A unit icosphere: evenly spread vertices, so spike tips look the same
    /// everywhere on the orb (a UV sphere would bunch vertices at the poles).
    public static func icosphere(subdivisions: Int) -> (positions: [SIMD3<Float>], indices: [UInt32]) {
        let t: Float = (1 + Float(5).squareRoot()) / 2
        var positions: [SIMD3<Float>] = [
            [-1, t, 0], [1, t, 0], [-1, -t, 0], [1, -t, 0],
            [0, -1, t], [0, 1, t], [0, -1, -t], [0, 1, -t],
            [t, 0, -1], [t, 0, 1], [-t, 0, -1], [-t, 0, 1],
        ].map { simd_normalize($0) }
        var faces: [SIMD3<UInt32>] = [
            [0, 11, 5], [0, 5, 1], [0, 1, 7], [0, 7, 10], [0, 10, 11],
            [1, 5, 9], [5, 11, 4], [11, 10, 2], [10, 7, 6], [7, 1, 8],
            [3, 9, 4], [3, 4, 2], [3, 2, 6], [3, 6, 8], [3, 8, 9],
            [4, 9, 5], [2, 4, 11], [6, 2, 10], [8, 6, 7], [9, 8, 1],
        ]

        for _ in 0..<subdivisions {
            var midpoints: [UInt64: UInt32] = [:]
            func midpoint(_ a: UInt32, _ b: UInt32) -> UInt32 {
                let key = UInt64(min(a, b)) << 32 | UInt64(max(a, b))
                if let index = midpoints[key] { return index }
                positions.append(simd_normalize((positions[Int(a)] + positions[Int(b)]) / 2))
                let index = UInt32(positions.count - 1)
                midpoints[key] = index
                return index
            }
            var next: [SIMD3<UInt32>] = []
            next.reserveCapacity(faces.count * 4)
            for f in faces {
                let ab = midpoint(f.x, f.y), bc = midpoint(f.y, f.z), ca = midpoint(f.z, f.x)
                next += [[f.x, ab, ca], [f.y, bc, ab], [f.z, ca, bc], [ab, bc, ca]]
            }
            faces = next
        }
        return (positions, faces.flatMap { [$0.x, $0.y, $0.z] })
    }

    /// `count` spike directions spread over the sphere on a Fibonacci spiral,
    /// each pushed well off its spiral spot by a fixed pseudo-random jitter so
    /// the orb looks grown rather than machined. A nudge that would land within
    /// `minSeparation` radians of an earlier spike is retried smaller, so
    /// spikes never stack. Deterministic: the same count always gives the
    /// same orb.
    public static func spikeDirections(
        count: Int,
        jitter: Float = OrbLook.spikeJitter,
        minSeparation: Float = OrbLook.spikeMinSeparation
    ) -> [SIMD3<Float>] {
        guard count > 0 else { return [] }
        var rng = SplitMix64(seed: 0x0_5EED_0F_0B)
        let golden: Float = .pi * (3 - Float(5).squareRoot())
        let maxDot = cos(minSeparation)
        let attempts = 16
        var directions: [SIMD3<Float>] = []
        for i in 0..<count {
            let y: Float = 1 - 2 * (Float(i) + 0.5) / Float(count)
            let r: Float = (1 - y * y).squareRoot()
            let phi: Float = golden * Float(i)
            let base = SIMD3<Float>(cos(phi) * r, y, sin(phi) * r)
            var chosen = base
            for attempt in 0..<attempts {
                let scale = jitter * (1 - Float(attempt) / Float(attempts))
                let nudge = SIMD3<Float>(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) * scale
                let candidate = simd_normalize(base + nudge)
                if directions.allSatisfy({ simd_dot($0, candidate) < maxDot }) {
                    chosen = candidate
                    break
                }
            }
            directions.append(chosen)
        }
        return directions
    }
}

/// Tiny deterministic PRNG, so the spike layout never changes between runs.
struct SplitMix64 {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    /// Uniform in -1...1.
    mutating func nextSigned() -> Float {
        Float(next() >> 40) / Float(1 << 24) * 2 - 1
    }
}
