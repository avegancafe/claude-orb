import Foundation
import simd

/// Bristling: while a session waits on the user (`Anticipation`), many small,
/// sharp spikes rise out of the fluid and twitch, like ferrofluid under a
/// magnet held close.
///
/// The spikes stand on a cellular field of sites fixed to the orb: a
/// cube-sphere grid of cells about `Style.cell` across, one site per cell,
/// jittered inside it and snapped to the nearest render-mesh point. Each site
/// has its own size, its own rank (the order it joins in as the level grows)
/// and its own twitch: two stepped noises at rates of its own, so every spike
/// jumps up and down on its own quick, irregular schedule, never one shared
/// wave. It is a pure function of time, so a held pose (Cel, on twos) holds
/// its spikes.
///
/// They're drawn as their own instanced geometry standing on the displaced
/// surface (the mesh point's position and normal, waves included), with a
/// flared profile whose base meets the fluid tangentially: far sharper than
/// the render mesh could show, at the cost of a few hundred thousand small
/// triangles while anyone waits and nothing otherwise.
public struct Bristle: Sendable {
    /// How a theme bristles.
    public struct Style: Equatable, Sendable {
        /// Sites: one per cell this many radians across.
        public var cell: Float
        /// A spike's height at level 1 (core radii), at full size.
        public var height: Float
        /// Its base radius (object units), at full size.
        public var radius: Float
        /// The share of its height that twitches.
        public var twitch: Float
        /// Multiplies the twitch rates (`OrbLook.bristleQuickRate`, `bristleSlowRate`).
        public var rate: Float
        /// The share of each twitch step spent moving (small snaps, near 1 sways).
        public var snap: Float
        /// The flare's power: higher is a thinner, sharper point.
        public var power: Float
        /// 0 for a pointed tip, 1 for a rounded dome (Jelly).
        public var roundness: Float
        /// Ink round each spike, object units (Cel); 0 for none.
        public var inkWidth: Float

        public init(
            cell: Float = OrbLook.bristleCell, height: Float = OrbLook.bristleHeight,
            radius: Float = OrbLook.bristleRadius, twitch: Float = OrbLook.bristleTwitch, rate: Float = 1,
            snap: Float = OrbLook.bristleSnap, power: Float = OrbLook.bristlePower, roundness: Float = 0,
            inkWidth: Float = 0
        ) {
            self.cell = cell
            self.height = height
            self.radius = radius
            self.twitch = twitch
            self.rate = rate
            self.snap = snap
            self.power = power
            self.roundness = roundness
            self.inkWidth = inkWidth
        }

        /// Ferrofluid: dense, metallic-sharp needles that snap.
        public static let ferrofluid = Style()

        /// J2 Navy: the same, a touch finer and sharper still.
        public static let navy = Style(radius: OrbLook.bristleRadius * 0.9, power: OrbLook.bristlePower * 1.2)

        /// Cel: fewer, bolder spikes, each inked, that snap between poses.
        public static let cel = Style(
            cell: OrbLook.bristleCell * 1.25, height: OrbLook.bristleHeight * 1.1, radius: OrbLook.bristleRadius * 1.3,
            snap: 0.1, power: 1.8, inkWidth: OrbLook.bristleCelInk)

        /// Jelly: squishy, round-tipped nubs that wobble rather than snap.
        public static let jelly = Style(
            cell: OrbLook.bristleCell * 1.2, height: OrbLook.bristleHeight * 0.65, radius: OrbLook.bristleRadius * 1.7,
            twitch: 0.7, rate: 0.55, snap: 0.95, power: 2, roundness: 1)

        /// Sea urchin: fine, straight needles (finer than its spines), slow
        /// as if underwater, printed in solid ink.
        public static let urchin = Style(
            cell: OrbLook.bristleCell * 1.1, height: OrbLook.bristleHeight * 1.1, radius: OrbLook.bristleRadius * 0.55,
            twitch: 0.45, rate: 0.4, snap: 0.6, power: 1.15)
    }

    /// One spike's place on the orb, fixed in the rest frame.
    public struct Site: Equatable, Sendable {
        /// The render-mesh point it stands on.
        public var vertex: UInt32
        /// That point's direction.
        public var direction: SIMD3<Float>
        /// Its size, `OrbLook.bristleMinSize`...1.
        public var size: Float
        /// When it joins in: it stands once the coverage passes this (0...1).
        public var rank: Float
        /// Its two twitch rates (Hz, before the style's rate) and phases.
        public var quickRate: Float
        public var slowRate: Float
        public var quickPhase: Float
        public var slowPhase: Float
        /// Seeds its twitch heights.
        public var seed: UInt64
    }

    public let style: Style
    public let sites: [Site]

    /// Sites for `style` on the render mesh with these unit `positions`.
    public init(style: Style, positions: [SIMD3<Float>]) {
        self.style = style
        let n = Int(max(1, (0.5 * Float.pi / max(style.cell, 1e-3)).rounded()))
        // Bucket the mesh's points by cell, to snap each site to the nearest.
        var buckets: [Int: [UInt32]] = [:]
        for (i, p) in positions.enumerated() {
            let c = Self.cell(of: p, n: n)
            buckets[c.key, default: []].append(UInt32(i))
        }
        // Jittered well off the grid, so no rows show; neighbours rarely touch.
        let room: Float = 0.42
        var sites: [Site] = []
        sites.reserveCapacity(6 * n * n)
        for face in 0..<6 {
            for i in 0..<n {
                for j in 0..<n {
                    var rng = SplitMix64(seed: UInt64(face * 1_000_003 + i * 1009 + j) &* 0x2545_F491_4F6C_DD1D)
                    let g = SIMD2<Float>(Float(i) + 0.5 + room * rng.nextSigned(), Float(j) + 0.5 + room * rng.nextSigned())
                    let d = Self.direction(face: face, g: g, n: n)
                    let key = Self.cell(of: d, n: n).key
                    var best: UInt32?
                    var bestDot: Float = -2
                    for v in buckets[key] ?? [] {
                        let c = simd_dot(positions[Int(v)], d)
                        if c > bestDot { bestDot = c; best = v }
                    }
                    guard let vertex = best else { continue }
                    func unit(_ r: inout SplitMix64) -> Float { r.nextSigned() * 0.5 + 0.5 }
                    let quick = OrbLook.bristleQuickRate, slow = OrbLook.bristleSlowRate
                    sites.append(Site(
                        vertex: vertex, direction: positions[Int(vertex)],
                        size: OrbLook.bristleMinSize + (1 - OrbLook.bristleMinSize) * unit(&rng),
                        rank: unit(&rng),
                        quickRate: quick.lowerBound + (quick.upperBound - quick.lowerBound) * unit(&rng),
                        slowRate: slow.lowerBound + (slow.upperBound - slow.lowerBound) * unit(&rng),
                        quickPhase: unit(&rng) * 97, slowPhase: unit(&rng) * 89, seed: rng.next()))
                }
            }
        }
        self.sites = sites
    }

    /// The share of sites standing at `level`: `bristleCoverage` at 1, all
    /// of them by `anticipationMaxLevel`.
    public static func coverage(level: Float) -> Float {
        min(1, OrbLook.bristleCoverage * max(level, 0))
    }

    /// How far up its twitch a site is at `time`, 0...1: two stepped noises,
    /// each holding a random height and then snapping (over `snap` of the
    /// step) to the next.
    public func twitch(_ site: Site, at time: Double) -> Float {
        let t = time.truncatingRemainder(dividingBy: 3600)
        let rate = Double(style.rate)
        let quick = Self.steps(t * Double(site.quickRate) * rate + Double(site.quickPhase), seed: site.seed, snap: style.snap)
        let slow = Self.steps(t * Double(site.slowRate) * rate + Double(site.slowPhase), seed: site.seed ^ 0xA5A5, snap: style.snap)
        return 0.6 * quick + 0.4 * slow
    }

    /// How much a site stands clear of the marks: 0 within reach of a tower's
    /// foot or a fresh valley, easing up to 1 past it.
    /// `heights` are the towers' as drawn, by session: a tower still
    /// snapping back after its session ended keeps its clearing.
    public static func clearance(
        _ direction: SIMD3<Float>, marks: [Mark], towerWidth: Float, heights: [String: Float] = [:]
    ) -> Float {
        var clear: Float = 1
        for mark in marks {
            let valley = min(1, abs(mark.valley) / (0.3 * OrbLook.valleyMaxHeight)) * OrbLook.bristleValleyClear
            let standing = mark.hasMagnet || (heights[mark.sessionID] ?? 0) > 0.005
            let tower = standing ? towerWidth * OrbLook.bristleTowerClear : 0
            let inner = max(valley, tower)
            guard inner > 0 else { continue }
            let angle = acos(max(-1, min(1, simd_dot(direction, mark.anchor))))
            guard angle < inner + OrbLook.bristleClearFade else { continue }
            let x = max(0, min(1, (angle - inner) / OrbLook.bristleClearFade))
            clear = min(clear, x * x * (3 - 2 * x))
            if clear == 0 { break }
        }
        return clear
    }

    /// Each standing spike at `level` and `time`, for the shader: the mesh
    /// point it stands on, its height and base radius (one entry each).
    /// Empty at level 0.
    public func instances(
        level: Float, time: Double, marks: [Mark], towerWidth: Float, heights: [String: Float] = [:]
    ) -> [SIMD4<Float>] {
        guard level > 0 else { return [] }
        let coverage = Self.coverage(level: level)
        let fade: Float = 0.12
        var out: [SIMD4<Float>] = []
        out.reserveCapacity(sites.count)
        for site in sites {
            let join = min(1, (coverage - site.rank * (1 - fade)) / fade)
            guard join > 0 else { continue }
            let clear = Self.clearance(site.direction, marks: marks, towerWidth: towerWidth, heights: heights)
            guard clear > 0 else { continue }
            let jump = 1 - style.twitch + style.twitch * twitch(site, at: time)
            let height = style.height * site.size * level * join * clear * jump
            guard height > 1e-4 else { continue }
            out.append(SIMD4(Float(site.vertex), height, style.radius * site.size * (0.7 + 0.3 * clear), 0))
        }
        return out
    }

    // MARK: Helpers

    /// A held random value per whole step of `x`, 0...1, that moves to the
    /// next one over the first `snap` of each step (smoothstep).
    static func steps(_ x: Double, seed: UInt64, snap: Float) -> Float {
        let i = Int64(x.rounded(.down))
        func value(_ k: Int64) -> Float {
            var rng = SplitMix64(seed: seed &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: k))
            return rng.nextSigned() * 0.5 + 0.5
        }
        let f = Float(x - Double(i)) / max(snap, 1e-3)
        let u = min(f, 1)
        let e = u * u * (3 - 2 * u)
        let previous = value(i - 1), next = value(i)
        return previous + (next - previous) * e
    }

    /// The cube-sphere cell (as the shader's `sphereCell`) holding direction `d`.
    static func cell(of d: SIMD3<Float>, n: Int) -> (face: Int, i: Int, j: Int, key: Int) {
        let a = simd_abs(d)
        let uv: SIMD2<Float>
        let face: Int
        if a.x >= a.y && a.x >= a.z { uv = SIMD2(d.y, d.z) / a.x; face = d.x > 0 ? 0 : 1 }
        else if a.y >= a.z { uv = SIMD2(d.x, d.z) / a.y; face = d.y > 0 ? 2 : 3 }
        else { uv = SIMD2(d.x, d.y) / a.z; face = d.z > 0 ? 4 : 5 }
        let even = SIMD2(atan(uv.x), atan(uv.y)) * (4 / Float.pi)
        let g = (even * 0.5 + 0.5) * Float(n)
        let i = min(max(Int(g.x), 0), n - 1), j = min(max(Int(g.y), 0), n - 1)
        return (face, i, j, (face * n + i) * n + j)
    }

    /// The direction at cell coordinate `g` (0...n across) on cube face `face`.
    static func direction(face: Int, g: SIMD2<Float>, n: Int) -> SIMD3<Float> {
        let even = g / Float(n) * 2 - 1
        let uv = SIMD2(tan(even.x * Float.pi / 4), tan(even.y * Float.pi / 4))
        let s: Float = face % 2 == 0 ? 1 : -1
        switch face / 2 {
        case 0: return simd_normalize(SIMD3(s, uv.x, uv.y))
        case 1: return simd_normalize(SIMD3(uv.x, s, uv.y))
        default: return simd_normalize(SIMD3(uv.x, uv.y, s))
        }
    }
}
