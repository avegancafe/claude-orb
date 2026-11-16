import Foundation
import simd

/// Bristling: while a session waits on the user (`Anticipation`), many small,
/// sharp spikes rise out of the fluid, swarm across it and twitch, like
/// ferrofluid chasing a magnet held close.
///
/// The spikes start on a cellular field of sites: a cube-sphere grid of
/// cells about `Style.cell` across, one site per cell, jittered inside it.
/// Each site has its own size, its own rank (the order it joins in as the
/// level grows) and its own twitch: two stepped noises at rates of its own,
/// so every spike jumps up and down on its own quick, irregular schedule,
/// never one shared wave.
///
/// While the fluid bristles the spikes swarm: they're carried round the orb
/// (in its rest frame, so they still turn with it) by a few drifting eddies.
/// Each eddy turns the surface round its own centre, faster near it, so the
/// flow neither bunches the spikes up nor leaves bald patches. The swarm
/// speeds up with the level. Over it drifts a slow noise field that sets how
/// tall the spikes are where they are: their heights shade from stubs to
/// full points across the orb, a gradient rather than "spike or no spike".
///
/// It keeps the spikes' places from frame to frame (`advance(to:level:)`)
/// with the fluid's clock rules: the same time moves nothing (a held pose on
/// twos holds), and going back or a long gap just picks up from there.
///
/// They're drawn as their own instanced geometry standing on the displaced
/// surface (the nearest render-mesh point's height and normal, so waves
/// carry them), with a flared profile whose base meets the fluid
/// tangentially: far sharper than the render mesh could show, at the cost of
/// a few hundred thousand small triangles while anyone waits and nothing
/// otherwise.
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
        /// How fast the swarm rushes round at level 1, radians a second at
        /// its quickest.
        public var swarm: Float
        /// How fast the height field drifts (its noise units a second).
        public var drift: Float

        public init(
            cell: Float = OrbLook.bristleCell, height: Float = OrbLook.bristleHeight,
            radius: Float = OrbLook.bristleRadius, twitch: Float = OrbLook.bristleTwitch, rate: Float = 1,
            snap: Float = OrbLook.bristleSnap, power: Float = OrbLook.bristlePower, roundness: Float = 0,
            inkWidth: Float = 0, swarm: Float = OrbLook.bristleSwarm, drift: Float = OrbLook.bristleFieldDrift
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
            self.swarm = swarm
            self.drift = drift
        }

        /// Ferrofluid: dense, metallic-sharp needles that snap and rush.
        public static let ferrofluid = Style()

        /// J2 Navy: the same, a touch finer and sharper still.
        public static let navy = Style(radius: OrbLook.bristleRadius * 0.9, power: OrbLook.bristlePower * 1.2)

        /// Cel: fewer, bolder spikes, each inked, that snap between poses.
        public static let cel = Style(
            cell: OrbLook.bristleCell * 1.25, height: OrbLook.bristleHeight * 1.1, radius: OrbLook.bristleRadius * 1.3,
            snap: 0.1, power: 1.8, inkWidth: OrbLook.bristleCelInk)

        /// Jelly: squishy, round-tipped spikes that wobble rather than snap,
        /// and drift along lazily.
        public static let jelly = Style(
            cell: OrbLook.bristleCell * 1.15, height: OrbLook.bristleHeight * 1.6, radius: OrbLook.bristleRadius * 1.6,
            twitch: 0.7, rate: 0.55, snap: 0.95, power: 2.2, roundness: 0.55,
            swarm: OrbLook.bristleSwarm * 0.5, drift: OrbLook.bristleFieldDrift * 0.6)

        /// Sea urchin: fine, straight needles (finer than its spines), slow
        /// as if underwater, printed in solid ink.
        public static let urchin = Style(
            cell: OrbLook.bristleCell * 1.1, height: OrbLook.bristleHeight * 1.1, radius: OrbLook.bristleRadius * 0.55,
            twitch: 0.45, rate: 0.4, snap: 0.6, power: 1.15,
            swarm: OrbLook.bristleSwarm * 0.3, drift: OrbLook.bristleFieldDrift * 0.4)
    }

    /// One spike: where it started on the orb and what it's like.
    public struct Site: Equatable, Sendable {
        /// Where it starts, a rest-frame direction.
        public var home: SIMD3<Float>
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

    /// One standing spike this frame, as the shader draws it.
    public struct Spike: Equatable, Sendable {
        /// Where it stands, a rest-frame direction.
        public var direction: SIMD3<Float>
        /// The render-mesh point nearest it, whose height and normal it stands on.
        public var vertex: UInt32
        /// Its height (core radii) and base radius (object units).
        public var height: Float
        public var radius: Float
    }

    public let style: Style
    public let sites: [Site]
    /// Each site's place now, a rest-frame direction.
    public private(set) var positions: [SIMD3<Float>]
    /// The clock time the swarm was last moved to; nil before the first.
    public private(set) var time: Double?
    /// The render mesh's points and, for finding the nearest, buckets of
    /// them by fine cube-sphere cell (`bucketStart` offsets into `bucketList`).
    private let mesh: [SIMD3<Float>]
    private let bucketCells: Int
    private let bucketStart: [Int32]
    private let bucketList: [UInt32]

    /// Sites for `style` on the render mesh with these unit `positions`.
    public init(style: Style, positions mesh: [SIMD3<Float>]) {
        self.style = style
        self.mesh = mesh
        // About two mesh points per bucket, so a lookup reads a handful.
        let fine = max(1, Int((Double(mesh.count) / 12).squareRoot().rounded()))
        bucketCells = fine
        var counts = [Int32](repeating: 0, count: 6 * fine * fine + 1)
        let keys = mesh.map { Self.cell(of: $0, n: fine).key }
        for k in keys { counts[k + 1] += 1 }
        for i in 1..<counts.count { counts[i] += counts[i - 1] }
        var fill = counts
        var list = [UInt32](repeating: 0, count: mesh.count)
        for (i, k) in keys.enumerated() {
            list[Int(fill[k])] = UInt32(i)
            fill[k] += 1
        }
        bucketStart = counts
        bucketList = list

        let n = Int(max(1, (0.5 * Float.pi / max(style.cell, 1e-3)).rounded()))
        // Jittered well off the grid, so no rows show; neighbours rarely touch.
        let room: Float = 0.42
        var sites: [Site] = []
        sites.reserveCapacity(6 * n * n)
        for face in 0..<6 {
            for i in 0..<n {
                for j in 0..<n {
                    var rng = SplitMix64(seed: UInt64(face * 1_000_003 + i * 1009 + j) &* 0x2545_F491_4F6C_DD1D)
                    let g = SIMD2<Float>(Float(i) + 0.5 + room * rng.nextSigned(), Float(j) + 0.5 + room * rng.nextSigned())
                    func unit(_ r: inout SplitMix64) -> Float { r.nextSigned() * 0.5 + 0.5 }
                    let quick = OrbLook.bristleQuickRate, slow = OrbLook.bristleSlowRate
                    sites.append(Site(
                        home: Self.direction(face: face, g: g, n: n),
                        size: OrbLook.bristleMinSize + (1 - OrbLook.bristleMinSize) * unit(&rng),
                        rank: unit(&rng),
                        quickRate: quick.lowerBound + (quick.upperBound - quick.lowerBound) * unit(&rng),
                        slowRate: slow.lowerBound + (slow.upperBound - slow.lowerBound) * unit(&rng),
                        quickPhase: unit(&rng) * 97, slowPhase: unit(&rng) * 89, seed: rng.next()))
                }
            }
        }
        self.sites = sites
        positions = sites.map(\.home)
    }

    // MARK: The swarm

    /// Moves the swarm on to `time` at `level`: each spike carried along the
    /// eddies (`flow`) for the time since the last call, faster as the level
    /// grows; held still at level 0. The same time moves nothing; going back,
    /// or a gap over `waveMaxCatchUp`, picks up from there without a jump.
    public mutating func advance(to time: Double, level: Float) {
        defer { self.time = time }
        guard let last = self.time, time > last, time - last <= OrbLook.waveMaxCatchUp, level > 0 else { return }
        // Sub-steps of at most 1/30 s, so a quick eddy doesn't fling a spike
        // off its circle.
        let total = time - last
        let count = max(1, Int((total * 30).rounded(.up)))
        let dt = Float(total / Double(count))
        let speed = style.swarm * min(level, OrbLook.anticipationMaxLevel)
        for k in 0..<count {
            let t = last + Double(k + 1) * Double(dt)
            let eddies = Self.eddies(at: t)
            for i in positions.indices {
                let p = positions[i]
                positions[i] = simd_normalize(p + Self.flow(p, eddies: eddies) * (speed * dt))
            }
        }
    }

    /// The eddies at `time`: each a centre drifting slowly round the orb and
    /// a strength (signed: which way it turns) that waxes and wanes.
    static func eddies(at time: Double) -> [(centre: SIMD3<Float>, strength: Float)] {
        let t = Float(time.truncatingRemainder(dividingBy: 3600))
        var out: [(centre: SIMD3<Float>, strength: Float)] = []
        for k in 0..<OrbLook.bristleEddies {
            var rng = SplitMix64(seed: UInt64(k + 1) &* 0xD1B5_4A32_D192_ED03)
            let a0 = rng.nextSigned(), a1 = rng.nextSigned(), a2 = rng.nextSigned()
            let axis = simd_normalize(SIMD3<Float>(a0, a1, a2 + 1e-3))
            let b0 = rng.nextSigned(), b1 = rng.nextSigned(), b2 = rng.nextSigned()
            let side: SIMD3<Float> = simd_cross(axis, SIMD3<Float>(b0, b1, b2))
            let start = simd_normalize(side + axis * 0.2)
            let wanderRate: Float = 0.15 + 0.15 * rng.nextSigned()
            let centre = simd_quatf(angle: t * wanderRate, axis: axis).act(start)
            let pulse: Float = 0.5 + 0.3 * rng.nextSigned()
            let phase: Float = 3 * rng.nextSigned()
            out.append((centre, sin(t * pulse + phase)))
        }
        return out
    }

    /// The swarm's velocity at `p` (tangent, radians a second at swarm speed
    /// 1): each eddy turns the surface about its centre, quickest a little way
    /// out from it and fading with distance. Turning about a centre at a
    /// speed set only by the distance from it never bunches or thins, so
    /// the spikes stay evenly spread however long they swarm.
    static func flow(_ p: SIMD3<Float>, eddies: [(centre: SIMD3<Float>, strength: Float)]) -> SIMD3<Float> {
        var v = SIMD3<Float>.zero
        for e in eddies {
            let away = 1 - simd_dot(p, e.centre)
            v += simd_cross(e.centre, p) * (e.strength * 2.2 * exp(-away / OrbLook.bristleEddyWidth))
        }
        return v
    }

    /// The height field at `p` and `time`, 0...1: smooth noise drifting
    /// across the orb, its low end a stub (`bristleFieldFloor`).
    public func field(_ p: SIMD3<Float>, at time: Double) -> Float {
        let t = Float(time.truncatingRemainder(dividingBy: 3600)) * style.drift
        let q = p * OrbLook.bristleFieldScale + SIMD3(t, 0.7 * t, -0.4 * t)
        let n = 0.65 * Self.noise(q) + 0.35 * Self.noise(q * 2.1 + 13.7)
        let x = max(0, min(1, (n - 0.25) / 0.5))
        let shaped = x * x * (3 - 2 * x)
        return OrbLook.bristleFieldFloor + (1 - OrbLook.bristleFieldFloor) * shaped
    }

    // MARK: The spikes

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

    /// How much a direction stands clear of the marks: 0 within reach of a
    /// tower's foot or a fresh valley, easing up to 1 past it. `heights` are
    /// the towers' as drawn, by session: a tower still snapping back after
    /// its session ended keeps its clearing.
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

    /// Each standing spike at `level` and `time`, where the swarm has them
    /// now. Empty at level 0.
    public func spikes(
        level: Float, time: Double, marks: [Mark], towerWidth: Float, heights: [String: Float] = [:]
    ) -> [Spike] {
        guard level > 0 else { return [] }
        let coverage = Self.coverage(level: level)
        let fade: Float = 0.12
        var out: [Spike] = []
        out.reserveCapacity(sites.count)
        for (i, site) in sites.enumerated() {
            let join = min(1, (coverage - site.rank * (1 - fade)) / fade)
            guard join > 0 else { continue }
            let p = positions[i]
            let clear = Self.clearance(p, marks: marks, towerWidth: towerWidth, heights: heights)
            guard clear > 0 else { continue }
            let jump: Float = 1 - style.twitch + style.twitch * twitch(site, at: time)
            let shade: Float = field(p, at: time)
            let reach: Float = style.height * site.size * level
            let height: Float = reach * join * clear * jump * shade
            guard height > 1e-4 else { continue }
            out.append(Spike(
                direction: p, vertex: nearestVertex(p), height: height,
                radius: style.radius * site.size * (0.7 + 0.3 * clear)))
        }
        return out
    }

    /// Two entries per spike, as the shader reads them: direction (xyz) and
    /// height (w); the mesh point it stands on (x) and its base radius (y).
    public static func shaderData(_ spikes: [Spike]) -> [SIMD4<Float>] {
        spikes.flatMap { [SIMD4($0.direction, $0.height), SIMD4(Float($0.vertex), $0.radius, 0, 0)] }
    }

    /// The render-mesh point nearest `p`, from its fine cell (or, should
    /// that be empty, the nearest of all).
    func nearestVertex(_ p: SIMD3<Float>) -> UInt32 {
        let key = Self.cell(of: p, n: bucketCells).key
        var best: UInt32 = 0, bestDot: Float = -2
        for k in Int(bucketStart[key])..<Int(bucketStart[key + 1]) {
            let v = bucketList[k]
            let c = simd_dot(mesh[Int(v)], p)
            if c > bestDot { bestDot = c; best = v }
        }
        if bestDot > -2 { return best }
        for (i, q) in mesh.enumerated() where simd_dot(q, p) > bestDot { bestDot = simd_dot(q, p); best = UInt32(i) }
        return best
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

    /// Smooth value noise in 0...1 over 3D.
    static func noise(_ p: SIMD3<Float>) -> Float {
        let i = SIMD3<Float>(p.x.rounded(.down), p.y.rounded(.down), p.z.rounded(.down))
        let f = p - i
        let u = f * f * (3 - 2 * f)
        func h(_ dx: Int32, _ dy: Int32, _ dz: Int32) -> Float {
            var x = UInt32(bitPattern: Int32(i.x) &+ dx) &* 0x8DA6_B343
            x ^= UInt32(bitPattern: Int32(i.y) &+ dy) &* 0xD816_3841
            x ^= UInt32(bitPattern: Int32(i.z) &+ dz) &* 0xCB1A_B31F
            x ^= x >> 15
            x = x &* 0x2C1B_3C6D
            x ^= x >> 12
            return Float(x >> 8) / Float(1 << 24)
        }
        let x00 = h(0, 0, 0) + (h(1, 0, 0) - h(0, 0, 0)) * u.x
        let x10 = h(0, 1, 0) + (h(1, 1, 0) - h(0, 1, 0)) * u.x
        let x01 = h(0, 0, 1) + (h(1, 0, 1) - h(0, 0, 1)) * u.x
        let x11 = h(0, 1, 1) + (h(1, 1, 1) - h(0, 1, 1)) * u.x
        let y0 = x00 + (x10 - x00) * u.y
        let y1 = x01 + (x11 - x01) * u.y
        return y0 + (y1 - y0) * u.z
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
