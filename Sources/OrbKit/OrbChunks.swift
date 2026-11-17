import Foundation
import simd

/// The chunks of firmer gelatin hanging inside the Jelly theme's body: a few
/// rough cubes of the same red, each with its own place in the body's rest
/// frame. They ride along as the orb turns, drift slowly round their places
/// and tumble a little, and lag the body's moves like masses on springs: a
/// spin starting or stopping, a drag or a click's squash leaves them behind
/// for a moment, they sway, and they settle. A
/// click also shoves them away from where the rock lands. Whatever pushes
/// them, no part of one ever gets past `Style.reach` from the middle, well
/// inside the lowest the surface can reach, so they never poke out.
///
/// Like `OrbFluid` it keeps state from frame to frame, with the same rules:
/// asking for the time it's already at moves nothing; going back in time, or
/// a gap longer than `OrbLook.waveMaxCatchUp`, starts again at rest, every
/// chunk where the body carries it.
///
/// The spring is in view space, chasing where the body's final transform
/// (spin, squash, whatever turns it) carries each chunk's home, so
/// any new way of moving the body sways the chunks without them knowing
/// about it. They're placed, and kept inside, in the rest frame.
public struct JellyChunks: Equatable, Sendable {
    public struct Style: Equatable, Sendable {
        public var count: Int
        public var sizes: ClosedRange<Float>
        public var irregularity: Float
        public var tones: ClosedRange<Float>
        /// How many times as much the chunks absorb per unit of path as the jello.
        public var density: Float
        /// How brightly their faces scatter the light that reaches them,
        /// wrapped how far, and their glint (strength, tightness).
        public var light: Float
        public var wrap: Float
        public var glint: Float
        public var glintPower: Float
        /// How much of what's behind them they scatter away, per core radius
        /// of path through them.
        public var cloudiness: Float
        /// How far their faces' normals bend towards the middle.
        public var rounding: Float
        /// No part of a chunk gets further than this from the middle.
        public var reach: Float
        public var gap: Float
        public var placementTries: Int
        public var innermost: Float
        public var drift: Float
        public var driftRate: Float
        public var driftRateSpread: Float
        public var driftFigure: Float
        public var tumble: Float
        /// The spring: ω (radians per second) and ζ.
        public var frequency: Float
        public var damping: Float
        public var kick: Float
        public var kickFarShare: Float
        public var waveCoupling: Float
        public var lagTilt: Float
        public var stepRate: Double
        public var seed: UInt64

        public static let standard = Style(
            count: OrbLook.jellyChunkCount, sizes: OrbLook.jellyChunkSizes,
            irregularity: OrbLook.jellyChunkIrregularity, tones: OrbLook.jellyChunkTones,
            density: OrbLook.jellyChunkDensity, light: OrbLook.jellyChunkLight, wrap: OrbLook.jellyChunkWrap,
            glint: OrbLook.jellyChunkGlint, glintPower: OrbLook.jellyChunkGlintPower,
            cloudiness: OrbLook.jellyChunkCloudiness, rounding: OrbLook.jellyChunkRounding,
            reach: OrbLook.jellyChunkReach, gap: OrbLook.jellyChunkGap,
            placementTries: OrbLook.jellyChunkPlacementTries, innermost: OrbLook.jellyChunkInnermost,
            drift: OrbLook.jellyChunkDrift, driftRate: OrbLook.jellyChunkDriftRate,
            driftRateSpread: OrbLook.jellyChunkDriftRateSpread, driftFigure: OrbLook.jellyChunkDriftFigure,
            tumble: OrbLook.jellyChunkTumble,
            frequency: OrbLook.jellyChunkFrequency, damping: OrbLook.jellyChunkDamping,
            kick: OrbLook.jellyChunkKick, kickFarShare: OrbLook.jellyChunkKickFarShare,
            waveCoupling: OrbLook.jellyChunkWaveCoupling,
            lagTilt: OrbLook.jellyChunkLagTilt, stepRate: OrbLook.jellyChunkStepRate, seed: OrbLook.jellyChunkSeed)
    }

    /// One chunk's make-up, picked once from the seed.
    public struct Chunk: Equatable, Sendable {
        /// Its place in the body's rest frame (object space).
        public var rest: SIMD3<Float>
        /// Half its width along each of its own axes.
        public var halfExtents: SIMD3<Float>
        /// Its tone, a multiplier on the body colour.
        public var tone: Float
        var tumbleAxis: SIMD3<Float>
        var tumbleRate: Float
        var tumblePhase: Float
        /// The plane it drifts in round its place, and where in the loop it starts.
        var driftA: SIMD3<Float>
        var driftB: SIMD3<Float>
        var driftPhase: Float
        var driftRate: Float

        /// The furthest any part of it gets from its centre, however it turns.
        public var boundingRadius: Float { simd_length(halfExtents) }
    }

    /// A click's rock landing, as the fluid saw it.
    public struct Impact: Equatable, Sendable {
        public var direction: SIMD3<Float>
        public var share: Float
        public var time: Double

        public init(direction: SIMD3<Float>, share: Float, time: Double) {
            self.direction = direction
            self.share = share
            self.time = time
        }
    }

    public let style: Style
    public let chunks: [Chunk]
    /// The time it has been stepped to; nil before the first `advance`.
    public private(set) var time: Double?
    /// Each chunk's centre now, in object space (never past `reach`).
    public private(set) var centres: [SIMD3<Float>]
    /// How far each chunk lags where the body would carry it, in object space.
    public private(set) var lags: [SIMD3<Float>]
    /// The spring's state, in view space.
    private var position: [SIMD3<Float>]
    private var velocity: [SIMD3<Float>]
    private var anchor: [SIMD3<Float>]

    public init(style: Style = .standard) {
        self.style = style
        chunks = Self.layout(style)
        centres = chunks.map(\.rest)
        lags = Array(repeating: .zero, count: chunks.count)
        position = centres
        velocity = lags
        anchor = centres
    }

    // MARK: Layout

    /// The chunks the seed gives: sizes and tones in their ranges, rest
    /// places spread through the body far enough apart, and far enough in
    /// that drifting and waves alone never reach `reach`.
    static func layout(_ style: Style) -> [Chunk] {
        var rng = SplitMix64(seed: style.seed)
        func unit() -> Float { rng.nextSigned() * 0.5 + 0.5 }
        func direction() -> SIMD3<Float> {
            while true {
                let v = SIMD3<Float>(rng.nextSigned(), rng.nextSigned(), rng.nextSigned())
                let l = simd_length(v)
                if l > 0.05 && l <= 1 { return v / l }
            }
        }
        let count = min(max(style.count, 0), OrbLook.jellyMaxChunks)
        var out: [Chunk] = []
        for _ in 0..<count {
            let half = style.sizes.lowerBound + (style.sizes.upperBound - style.sizes.lowerBound) * unit()
            let stretch = SIMD3<Float>(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) * style.irregularity
            let extents = half * (SIMD3<Float>(repeating: 1) + stretch)
            let bound = simd_length(extents)
            let room = max(style.reach - bound - style.drift - style.waveCoupling * OrbLook.waveMaxHeight, 0)
            // Spread out: the first of a few tries clear of the others by
            // `gap`, or failing that the one furthest from them.
            var best = SIMD3<Float>.zero, bestGap = -Float.infinity
            for _ in 0..<max(style.placementTries, 1) {
                let p = direction() * room * (style.innermost + (1 - style.innermost) * unit().squareRoot())
                let gap = out.map { simd_distance($0.rest, p) - $0.boundingRadius - bound }.min() ?? .infinity
                if gap > bestGap { best = p; bestGap = gap }
                if gap >= style.gap { break }
            }
            let a = direction()
            let b = simd_normalize(simd_cross(a, abs(a.y) < 0.9 ? [0, 1, 0] : [1, 0, 0]))
            out.append(Chunk(
                rest: best, halfExtents: extents,
                tone: style.tones.lowerBound + (style.tones.upperBound - style.tones.lowerBound) * unit(),
                tumbleAxis: direction(), tumbleRate: style.tumble * rng.nextSigned(),
                tumblePhase: unit() * 2 * .pi,
                driftA: a, driftB: simd_cross(a, b), driftPhase: unit(),
                driftRate: style.driftRate * (1 + style.driftRateSpread * rng.nextSigned())))
        }
        return out
    }

    // MARK: Stepping

    /// Where the body would carry chunk `i` at `time`, in its rest frame:
    /// its place, drifted round its loop, lifted or dropped by the wave
    /// `wave` over it.
    func home(_ i: Int, at time: Double, wave: Float) -> SIMD3<Float> {
        let c = chunks[i]
        let cycles = (time * Double(c.driftRate) + Double(c.driftPhase)).truncatingRemainder(dividingBy: 1)
        let angle = Float(cycles * 2 * .pi)
        // A loop that goes twice as fast one way: a slow figure of eight.
        let drift = style.drift * (c.driftA * sin(angle) + c.driftB * sin(2 * angle) * style.driftFigure)
        let p = c.rest + drift
        let depth = simd_length(p)
        guard depth > 1e-4 else { return p }
        return p * (1 + style.waveCoupling * wave)
    }

    /// Steps the chunks to `time` (seconds since the reference date), the
    /// body's final transform (object to view space) now being `model`.
    /// - Parameters:
    ///   - waveHeight: the wave over a rest-frame direction, to bob on.
    ///   - impacts: recent rocks; each one landing after the last step shoves.
    public mutating func advance(
        to time: Double, model: simd_float4x4, waveHeight: (SIMD3<Float>) -> Float = { _ in 0 },
        impacts: [Impact] = []
    ) {
        let homes = chunks.indices.map { i -> SIMD3<Float> in
            let rest = chunks[i].rest
            let dir = simd_length(rest) > 1e-4 ? simd_normalize(rest) : [0, 0, 1]
            return home(i, at: time, wave: waveHeight(dir))
        }
        let anchors = homes.map { Self.apply(model, $0) }
        guard let now = self.time, time >= now, time - now <= OrbLook.waveMaxCatchUp else {
            // At rest: every chunk where the body carries it.
            position = anchors
            velocity = Array(repeating: .zero, count: chunks.count)
            anchor = anchors
            self.time = time
            place(model: model, homes: homes)
            return
        }
        guard time > now else {
            // The same moment: nothing moves in the rest frame, even if the
            // body was posed differently.
            for i in chunks.indices { position[i] = Self.apply(model, homes[i] + lags[i]) }
            anchor = anchors
            place(model: model, homes: homes)
            return
        }
        let elapsed = time - now
        let anchorSpeed = chunks.indices.map { (anchors[$0] - anchor[$0]) / Float(elapsed) }
        // Rocks that landed since the last step shove the chunks away from
        // where they hit, nearer ones harder.
        let linear = Self.linear(model)
        for impact in impacts where impact.time > now && impact.time <= time {
            let d = simd_normalize(impact.direction)
            for i in chunks.indices {
                let facing = 0.5 + 0.5 * simd_dot(d, simd_normalize(homes[i] + [0, 0, 1e-6]))
                let near = style.kickFarShare + (1 - style.kickFarShare) * facing
                velocity[i] += linear * (-d * style.kick * impact.share * near)
            }
        }
        let steps = max(1, Int((elapsed * style.stepRate).rounded(.up)))
        let dt = Float(elapsed / Double(steps))
        let w = style.frequency, z = style.damping
        for i in chunks.indices {
            var x = position[i], v = velocity[i]
            for s in 1...steps {
                let a = anchor[i] + anchorSpeed[i] * (Float(s) * dt)
                // Split up so the type checker doesn't time out on newer toolchains.
                let spring = (x - a) * (-w * w)
                let damper = (v - anchorSpeed[i]) * (2 * z * w)
                v += (spring - damper) * dt
                x += v * dt
            }
            position[i] = x
            velocity[i] = v
        }
        anchor = anchors
        self.time = time
        place(model: model, homes: homes, anchorSpeed: anchorSpeed)
    }

    /// Works out each chunk's centre in the rest frame from its spring, and
    /// holds it inside `reach`: a chunk pushed out to it stops there, losing
    /// its outward speed.
    private mutating func place(model: simd_float4x4, homes: [SIMD3<Float>], anchorSpeed: [SIMD3<Float>]? = nil) {
        let inverse = model.inverse
        let linear = Self.linear(model)
        for i in chunks.indices {
            var p = Self.apply(inverse, position[i])
            let limit = max(style.reach - chunks[i].boundingRadius, 0)
            let r = simd_length(p)
            if r > limit {
                p *= limit / r
                position[i] = Self.apply(model, p)
                let out = simd_normalize(linear * (p / max(limit, 1e-6)))
                let carried = anchorSpeed?[i] ?? .zero
                let outward = simd_dot(velocity[i] - carried, out)
                if outward > 0 { velocity[i] -= outward * out }
            }
            centres[i] = p
            lags[i] = p - homes[i]
        }
    }

    // MARK: Reading it

    /// Chunk `i`'s orientation in the rest frame: its slow tumble, tilted
    /// towards where it's being dragged while it lags.
    public func rotation(_ i: Int) -> simd_float3x3 {
        let c = chunks[i]
        let t = time ?? 0
        let turns = (t * Double(c.tumbleRate) / (2 * .pi)).truncatingRemainder(dividingBy: 1)
        var q = simd_quatf(angle: c.tumblePhase + Float(turns * 2 * .pi), axis: c.tumbleAxis)
        let lag = lags[i]
        let axis = simd_cross(SIMD3<Float>(0, 1, 0), lag)
        if simd_length(axis) > 1e-6 {
            q = simd_quatf(angle: style.lagTilt * simd_length(lag), axis: simd_normalize(axis)) * q
        }
        return simd_float3x3(q)
    }

    /// What the shader reads, four entries per chunk: centre (xyz, rest
    /// frame) and tone (w); then the chunk's axes as the columns of its
    /// rotation (xyz), each with the half-width along it (w).
    public func shaderData() -> [SIMD4<Float>] {
        chunks.indices.flatMap { i -> [SIMD4<Float>] in
            let r = rotation(i), h = chunks[i].halfExtents
            return [SIMD4(centres[i], chunks[i].tone),
                    SIMD4(r.columns.0, h.x), SIMD4(r.columns.1, h.y), SIMD4(r.columns.2, h.z)]
        }
    }

    static func apply(_ m: simd_float4x4, _ p: SIMD3<Float>) -> SIMD3<Float> {
        let v = m * SIMD4(p, 1)
        return SIMD3(v.x, v.y, v.z)
    }

    static func linear(_ m: simd_float4x4) -> simd_float3x3 {
        simd_float3x3(columns: (
            SIMD3(m.columns.0.x, m.columns.0.y, m.columns.0.z),
            SIMD3(m.columns.1.x, m.columns.1.y, m.columns.1.z),
            SIMD3(m.columns.2.x, m.columns.2.y, m.columns.2.z)))
    }
}
