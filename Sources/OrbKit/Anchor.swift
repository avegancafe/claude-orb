import Foundation
import simd

/// Picks the anchor a session claims on the orb's surface: a unit vector,
/// chosen with seeded 3D noise so it looks random but is the same every time
/// for the same session id.
///
/// The pick depends on the anchors that already exist, because a new anchor
/// keeps its distance from them. So the anchor a session gets depends on the
/// order sessions arrive in. Once assigned, an anchor never moves.
public enum Anchor {
    /// The smallest angle a new anchor keeps from every existing one, so marks
    /// from different sessions don't pile up on each other.
    public static let minimumSeparationDegrees = 25.0
    /// How many derived seeds to try before giving up on the separation and
    /// taking the best-spaced candidate seen.
    public static let maximumTries = 64
    /// Directions sampled per try; the one where the noise field peaks wins.
    public static let candidatesPerTry = 32
    /// How finely the noise field varies over the sphere.
    static let noiseFrequency = 2.5

    /// The anchor for `sessionID`, keeping `minimumSeparationDegrees` from
    /// `existing` when it can.
    public static func pick(for sessionID: String, avoiding existing: [SIMD3<Double>]) -> SIMD3<Double> {
        let minimumCos = cos(minimumSeparationDegrees * .pi / 180)
        let seed = StableHash.fnv1a64(sessionID)
        var best: (point: SIMD3<Double>, closestCos: Double)?

        for attempt in 0..<maximumTries {
            var rng = AnchorRandom(seed: seed &+ UInt64(attempt) &* 0x9E37_79B9_7F4A_7C15)
            let field = ValueNoise3D(seed: rng.next())
            var pickThisTry: (point: SIMD3<Double>, value: Double)?

            for _ in 0..<candidatesPerTry {
                let candidate = rng.nextUnitVector()
                let closest = existing.map { simd_dot($0, candidate) }.max() ?? -1
                if best == nil || closest < best!.closestCos {
                    best = (candidate, closest)
                }
                guard closest <= minimumCos else { continue }
                let value = field.fractal(candidate * noiseFrequency)
                if pickThisTry == nil || value > pickThisTry!.value {
                    pickThisTry = (candidate, value)
                }
            }
            if let pickThisTry { return pickThisTry.point }
        }
        // Crowded orb: accept the candidate furthest from its nearest neighbour.
        return best!.point
    }

    /// The angle between two unit vectors, in degrees.
    public static func degrees(between a: SIMD3<Double>, _ b: SIMD3<Double>) -> Double {
        acos(min(1, max(-1, simd_dot(a, b)))) * 180 / .pi
    }
}

/// FNV-1a over UTF-8 bytes. Unlike `Hasher`, which is seeded randomly per
/// process, it gives the same value on every launch, so anchors stay put.
enum StableHash {
    static func fnv1a64(_ string: String) -> UInt64 {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in string.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}

/// SplitMix64 (Steele, Lea & Flood): a small, fast, seedable generator. Kept
/// apart from OrbMesh's copy so anchors never move when the look changes.
struct AnchorRandom: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        return AnchorRandom.mix(state)
    }

    static func mix(_ value: UInt64) -> UInt64 {
        var z = value
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A number in [0, 1).
    mutating func nextUnit() -> Double {
        Double(next() >> 11) / Double(UInt64(1) << 53)
    }

    /// A direction spread uniformly over the sphere.
    mutating func nextUnitVector() -> SIMD3<Double> {
        let z = 2 * nextUnit() - 1
        let angle = 2 * Double.pi * nextUnit()
        let r = (1 - z * z).squareRoot()
        return SIMD3(r * cos(angle), r * sin(angle), z)
    }
}

/// Seeded 3D value noise: random values on an integer lattice, blended with a
/// smoothstep. Close enough to Perlin noise for picking points, and simple.
struct ValueNoise3D {
    let seed: UInt64

    /// Two octaves summed, roughly in [0, 1].
    func fractal(_ p: SIMD3<Double>) -> Double {
        (value(p) * 2 + value(p * 2 + 17.3)) / 3
    }

    func value(_ p: SIMD3<Double>) -> Double {
        let cell = SIMD3(p.x.rounded(.down), p.y.rounded(.down), p.z.rounded(.down))
        let f = p - cell
        let t = f * f * (3 - 2 * f)
        let (x, y, z) = (Int64(cell.x), Int64(cell.y), Int64(cell.z))

        func corner(_ dx: Int64, _ dy: Int64, _ dz: Int64) -> Double {
            lattice(x + dx, y + dy, z + dz)
        }
        func lerp(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }

        let x00 = lerp(corner(0, 0, 0), corner(1, 0, 0), t.x)
        let x10 = lerp(corner(0, 1, 0), corner(1, 1, 0), t.x)
        let x01 = lerp(corner(0, 0, 1), corner(1, 0, 1), t.x)
        let x11 = lerp(corner(0, 1, 1), corner(1, 1, 1), t.x)
        return lerp(lerp(x00, x10, t.y), lerp(x01, x11, t.y), t.z)
    }

    private func lattice(_ x: Int64, _ y: Int64, _ z: Int64) -> Double {
        var h = seed
        h = AnchorRandom.mix(h ^ UInt64(bitPattern: x))
        h = AnchorRandom.mix(h ^ UInt64(bitPattern: y))
        h = AnchorRandom.mix(h ^ UInt64(bitPattern: z))
        return Double(h >> 11) / Double(UInt64(1) << 53)
    }
}
