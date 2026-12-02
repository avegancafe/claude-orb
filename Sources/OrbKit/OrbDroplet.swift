import Accelerate
import Foundation
import simd

/// Which model moves the fluid's surface: a free droplet's shape modes, or
/// the wave grid. Picked in the menu bar ("Fluid"), kept in the settings.
/// Towers, raindrops, clicks and the slosh drive either one the same way.
public enum FluidModel: String, CaseIterable, Sendable {
    /// A small free droplet (`OrbDroplet`): it wobbles as a whole, squashing
    /// and stretching, and jitters about its place.
    case droplet
    /// The wave grid (`OrbFluid`'s wave equation): rings rolling across a
    /// wide sea.
    case waves

    /// What the app starts with until the menu says otherwise: the droplet,
    /// while it's being tried out.
    public static let `default` = FluidModel.droplet

    /// The model kept in the settings under this raw value; the default for
    /// none or one it doesn't know.
    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .default
    }

    /// How fast this model's motion runs, as a multiple of its tuning: the
    /// wave grid's rings travel at `speed` times the theme's wave speed, and
    /// the droplet's wobble is time-stretched by it (every mode's frequency
    /// and damping scaled together, so it swings the same way, only slower).
    public var speed: Float {
        switch self {
        case .droplet: return OrbLook.dropletSpeed
        case .waves: return OrbLook.wavesSpeed
        }
    }

    /// Name in the menu.
    public var title: String {
        switch self {
        case .droplet: return "Droplet"
        case .waves: return "Waves"
        }
    }
}

/// The fluid's surface as a small free droplet: a linearised Rayleigh drop
/// with Lamb's viscous damping.
///
/// The surface height is a sum of real spherical harmonics,
///
///     h(dir, t) = Σ_{l=2..L} Σ_m a_lm(t) Y_lm(dir),
///
/// and each coefficient is a damped oscillator,
///
///     ä_lm = −ω_l² a_lm − 2γ_l ȧ_lm + forcing,
///     ω_l² = Ω² · l(l−1)(l+2)      (Rayleigh, surface tension)
///     γ_l  = Γ · (l−1)(2l+1)       (Lamb, viscosity)
///
/// so fine detail rings faster and dies far faster than the broad squash
/// and stretch of l = 2, 3, 4, which carry the visible wobble. There's no
/// l = 0, so the volume never changes. l = 1 is the whole body moving: it's
/// kept apart, as a small offset of the body on a weak spring back to the
/// middle (`bodyOffset`), so the droplet jitters about and comes back, and
/// everything on it rides along.
///
/// Forcing arrives as a change in the surface's speed at each wave-grid
/// point (the same field the wave grid would get), projected onto the
/// modes and tapered towards L (`taper`) so a point kick doesn't ring the
/// top mode. Each step advances every mode exactly (its damped oscillator's
/// own propagator), so it stays stable however stiff the top modes are.
/// Heights at the grid's points are one matrix-vector product (`heights`).
final class OrbDroplet {
    /// The harmonics on one grid: shared by every droplet on it.
    struct Basis {
        /// Highest degree kept.
        let maxDegree: Int
        let pointCount: Int
        /// Modes, l = 2...L, m = −l...l in order.
        let modeCount: Int
        /// Each mode's degree l.
        let degrees: [Int]
        /// Y_lm at every point, row-major: point i's modes at i * modeCount.
        let values: [Float]
        /// Each point's share of the sphere (its spherical Voronoi-ish
        /// area), summing to 4π: the quadrature weight for projecting onto
        /// the modes.
        let weights: [Float]
        /// The points' coordinates, split, for the l = 1 projection.
        let x: [Float], y: [Float], z: [Float]
    }

    /// The droplet's tuning, from a theme's motion (`parameters(for:)`).
    struct Parameters: Equatable {
        /// Rayleigh's Ω: ω_l² = Ω² · l(l−1)(l+2).
        var omega: Float
        /// Lamb's Γ: γ_l = Γ · (l−1)(2l+1).
        var gamma: Float
        /// The whole body's spring back to the middle, and its damping.
        var bodyFrequency: Float
        var bodyDamping: Float

        func frequencySquared(_ l: Int) -> Float { omega * omega * Float(l * (l - 1) * (l + 2)) }
        func damping(_ l: Int) -> Float { gamma * Float((l - 1) * (2 * l + 1)) }
    }

    let basis: Basis
    /// Mode amplitudes (core radii) and their speeds.
    private(set) var amplitude: [Float]
    private(set) var velocity: [Float]
    /// The whole body's offset from the middle (object space, core radii)
    /// and its speed: the l = 1 mode.
    private(set) var body: SIMD3<Float> = .zero
    private(set) var bodySpeed: SIMD3<Float> = .zero
    /// Bumped whenever the modes change, so readers know to recompute heights.
    private(set) var revision = 0
    /// Changes to the surface's speed waiting for the next step, per point.
    private var pending: [Float]
    private var hasPending = false
    /// Scratch, per point and per mode.
    private var work: [Float]
    private var projected: [Float]
    /// Tiny random kicks on l = 1...3 every step (core radii per second per
    /// √second), so a droplet left alone still trembles. 0 for none.
    var idleJitter: Float = OrbLook.dropletIdleJitter

    /// Per-mode propagator for one step (a 2×2 per mode), the taper and
    /// ω_l², for the parameters and step they were built for.
    private var propagator: (key: Parameters, dt: Float)?
    private var p00: [Float] = [], p01: [Float] = [], p10: [Float] = [], p11: [Float] = []
    private var omegaSquared: [Float] = []
    private var bodyPropagator = simd_float2x2(1)
    private var parameters = Parameters(omega: 0, gamma: 0, bodyFrequency: 0, bodyDamping: 0)
    /// Each mode's taper (`taper(_:)`).
    let modeTaper: [Float]

    init(points: [SIMD3<Float>], triangles: [UInt32]) {
        let basis = Self.basis(points: points, triangles: triangles)
        self.basis = basis
        amplitude = [Float](repeating: 0, count: basis.modeCount)
        velocity = amplitude
        projected = amplitude
        pending = [Float](repeating: 0, count: basis.pointCount)
        work = pending
        modeTaper = basis.degrees.map { Self.taper($0, maxDegree: basis.maxDegree) }
    }

    /// Still and round, in the middle.
    func reset() {
        for k in amplitude.indices {
            amplitude[k] = 0
            velocity[k] = 0
        }
        for i in pending.indices { pending[i] = 0 }
        hasPending = false
        body = .zero
        bodySpeed = .zero
        revision += 1
    }

    /// How much of a kick reaches degree `l`: 1 for the broad modes, rolling
    /// smoothly off to nearly nothing at the top one, so a point kick
    /// doesn't ring the finest mode the grid can carry (Gibbs).
    static func taper(_ l: Int, maxDegree: Int) -> Float {
        let c = cos(Float.pi / 2 * Float(l) / Float(maxDegree + 1))
        return c * c
    }

    /// The droplet's tuning for a theme. Its l = 2 rings as the wave grid's
    /// l = 2 would from the wave speed alone (ω² = 6c² on the unit sphere;
    /// not the grid's stiffness k, which would make Sea urchin's stiff, heavy
    /// sea the quickest drop), and is damped as the grid damps it (γ/2), so
    /// each theme keeps its character (Jelly springiest, Sea urchin heavy
    /// and slow); then it's scaled up to a small drop's quicker wobble.
    static func parameters(for motion: OrbTheme.Motion) -> Parameters {
        let gridOmega2 = 6 * motion.waveSpeed * motion.waveSpeed
        let speed = FluidModel.droplet.speed
        let omega = (gridOmega2 / 8).squareRoot() * OrbLook.dropletFrequencyScale * speed
        let gamma = motion.waveDamping / 10 * OrbLook.dropletDampingScale * speed
        let omega2 = omega * Float(8).squareRoot()
        return Parameters(omega: omega, gamma: gamma,
                          bodyFrequency: OrbLook.dropletBodyFrequency * omega2,
                          bodyDamping: OrbLook.dropletBodyDamping * gamma * 5)
    }

    // MARK: Forcing

    /// Changes the surface's speed at point `i` by `delta` (core radii per
    /// second), on the next step.
    func kick(point i: Int, by delta: Float) {
        pending[i] += delta
        hasPending = true
    }

    // MARK: Stepping

    /// One step of `dt`: this step's forcing (`force`, per point, an
    /// acceleration, plus any kicks) goes into the modes, then every mode
    /// and the body ring on exactly. `time` seeds the idle jitter.
    func step(dt: Float, time: Double, motion: OrbTheme.Motion, force: [Float]) {
        prepare(motion: motion, dt: dt)
        let n = basis.pointCount, m = basis.modeCount
        var any = hasPending
        if !any {
            var peak: Float = 0
            force.withUnsafeBufferPointer { vDSP_maxmgv($0.baseAddress!, 1, &peak, vDSP_Length(n)) }
            any = peak > 0
        }
        if any {
            // The change in speed this step, weighted by each point's share
            // of the sphere: Δv_i = dt·f_i·forceGain + kicks_i·kickGain. Both
            // are scaled up (`dropletForceGain`, `dropletKickGain`): a push
            // spread over a whole small drop moves it far less than the same
            // push on one patch of a sea.
            var step = dt * OrbLook.dropletForceGain / OrbLook.dropletKickGain
            force.withUnsafeBufferPointer { f in
                pending.withUnsafeBufferPointer { p in
                    work.withUnsafeMutableBufferPointer { w in
                        basis.weights.withUnsafeBufferPointer { q in
                            vDSP_vsma(f.baseAddress!, 1, &step, p.baseAddress!, 1, w.baseAddress!, 1, vDSP_Length(n))
                            vDSP_vmul(w.baseAddress!, 1, q.baseAddress!, 1, w.baseAddress!, 1, vDSP_Length(n))
                            var gain = OrbLook.dropletKickGain
                            vDSP_vsmul(w.baseAddress!, 1, &gain, w.baseAddress!, 1, vDSP_Length(n))
                        }
                    }
                }
            }
            // Onto the shape modes: c = Yᵀ (w ∘ Δv).
            basis.values.withUnsafeBufferPointer { y in
                work.withUnsafeBufferPointer { w in
                    projected.withUnsafeMutableBufferPointer { c in
                        cblas_sgemv(CblasRowMajor, CblasTrans, Int32(n), Int32(m), 1, y.baseAddress!, Int32(m),
                                    w.baseAddress!, 1, 0, c.baseAddress!, 1)
                    }
                }
            }
            for k in 0..<m { velocity[k] += modeTaper[k] * projected[k] }
            // Onto l = 1, the whole body: a speed field u·p moves the
            // surface as a shift by u would, u = (3/4π) ∫ Δv p dΩ.
            var u = SIMD3<Float>.zero
            work.withUnsafeBufferPointer { w in
                vDSP_dotpr(w.baseAddress!, 1, basis.x, 1, &u.x, vDSP_Length(n))
                vDSP_dotpr(w.baseAddress!, 1, basis.y, 1, &u.y, vDSP_Length(n))
                vDSP_dotpr(w.baseAddress!, 1, basis.z, 1, &u.z, vDSP_Length(n))
            }
            bodySpeed += Self.taper(1, maxDegree: basis.maxDegree) * 3 / (4 * .pi) * u
            if hasPending {
                for i in 0..<n { pending[i] = 0 }
                hasPending = false
            }
        }
        if idleJitter > 0 { jitter(dt: dt, time: time) }
        limitSpeeds()

        // Every mode on its own exact propagator.
        amplitude.withUnsafeMutableBufferPointer { ab in
            velocity.withUnsafeMutableBufferPointer { vb in
                let a = ab.baseAddress!, v = vb.baseAddress!
                var k = 0
                while k < m {
                    let a0 = a[k], v0 = v[k]
                    a[k] = p00[k] * a0 + p01[k] * v0
                    v[k] = p10[k] * a0 + p11[k] * v0
                    k += 1
                }
            }
        }
        let p = bodyPropagator
        let b0 = body, s0 = bodySpeed
        body = p[0][0] * b0 + p[1][0] * s0
        bodySpeed = p[0][1] * b0 + p[1][1] * s0
        revision += 1
    }

    /// However hard the clicks pile up, the surface's mean speed stays under
    /// `dropletMaxSpeed` and the body's under `dropletMaxBodySpeed`, so the
    /// wobble saturates instead of growing (the wave grid's `pushMaxSpeed`).
    private func limitSpeeds() {
        var sum: Float = 0
        vDSP_svesq(velocity, 1, &sum, vDSP_Length(velocity.count))
        // Σ ȧ² is ∫ v² dΩ (the modes are orthonormal): 4π · mean square.
        let cap = 4 * Float.pi * OrbLook.dropletMaxSpeed * OrbLook.dropletMaxSpeed
        if sum > cap {
            var scale = (cap / sum).squareRoot()
            vDSP_vsmul(velocity, 1, &scale, &velocity, 1, vDSP_Length(velocity.count))
        }
        let speed = simd_length(bodySpeed)
        if speed > OrbLook.dropletMaxBodySpeed { bodySpeed *= OrbLook.dropletMaxBodySpeed / speed }
    }

    /// Tiny random kicks on the broadest modes, l = 1 (the body) to 3: a
    /// pure function of the step's time, so a render is repeatable.
    private func jitter(dt: Float, time: Double) {
        let tick = UInt64(bitPattern: Int64((time * OrbLook.waveStepRate).rounded()))
        let size = idleJitter * dt.squareRoot()
        for k in 0..<basis.modeCount where basis.degrees[k] <= 3 {
            velocity[k] += size * Self.noise(tick, UInt64(k + 3))
        }
        let shove = SIMD3(Self.noise(tick, 0), Self.noise(tick, 1), Self.noise(tick, 2))
        bodySpeed += size * OrbLook.dropletJitterBodyShare * shove
    }

    /// Uniform in −√3...√3 (unit variance), from a hash of the step and a slot.
    static func noise(_ tick: UInt64, _ slot: UInt64) -> Float {
        var h = tick &* 0x9E37_79B9_7F4A_7C15 ^ (slot &* 0xBF58_476D_1CE4_E5B9)
        h ^= h >> 31
        h = h &* 0x94D0_49BB_1331_11EB
        h ^= h >> 29
        let unit = Float(h >> 40) / Float(1 << 24)
        return (2 * unit - 1) * Float(3).squareRoot()
    }

    /// Builds the propagators when the theme or the step changes.
    private func prepare(motion: OrbTheme.Motion, dt: Float) {
        let params = Self.parameters(for: motion)
        if let built = propagator, built.key == params, built.dt == dt { return }
        parameters = params
        let m = basis.modeCount
        p00 = [Float](repeating: 0, count: m); p01 = p00; p10 = p00; p11 = p00
        omegaSquared = p00
        var byDegree: [Int: simd_float2x2] = [:]
        for k in 0..<m {
            let l = basis.degrees[k]
            let w2 = params.frequencySquared(l)
            omegaSquared[k] = w2
            let p = byDegree[l] ?? Self.propagator(omegaSquared: Double(w2), damping: Double(params.damping(l)), dt: Double(dt))
            byDegree[l] = p
            p00[k] = p[0][0]; p01[k] = p[1][0]; p10[k] = p[0][1]; p11[k] = p[1][1]
        }
        bodyPropagator = Self.propagator(
            omegaSquared: Double(params.bodyFrequency * params.bodyFrequency),
            damping: Double(params.bodyDamping), dt: Double(dt))
        propagator = (params, dt)
    }

    /// The exact step of `ẍ = −ω²x − 2γẋ` over `dt`, as a matrix taking
    /// (x, ẋ) to their values `dt` later (columns: what x and ẋ each
    /// contribute). Under-, critically and overdamped alike.
    static func propagator(omegaSquared w2: Double, damping g: Double, dt: Double) -> simd_float2x2 {
        let d = w2 - g * g
        let decay = exp(-g * dt)
        let c: Double, s: Double   // cos-like, and sin-like / root
        if abs(d) * dt * dt < 1e-6 {
            // Near critical: the series, to stay accurate.
            c = 1 - d * dt * dt / 2
            s = dt * (1 - d * dt * dt / 6)
        } else if d > 0 {
            let r = d.squareRoot()
            c = cos(r * dt)
            s = sin(r * dt) / r
        } else {
            let r = (-d).squareRoot()
            c = cosh(r * dt)
            s = sinh(r * dt) / r
        }
        let xx = decay * (c + g * s), xv = decay * s
        let vx = -decay * w2 * s, vv = decay * (c - g * s)
        // Column 0 is what x contributes, column 1 what ẋ does.
        return simd_float2x2(columns: (SIMD2(Float(xx), Float(vx)), SIMD2(Float(xv), Float(vv))))
    }

    // MARK: Reading it

    /// The surface's height at every grid point: Y · a.
    func heights(into out: inout [Float]) {
        let n = basis.pointCount, m = basis.modeCount
        basis.values.withUnsafeBufferPointer { y in
            amplitude.withUnsafeBufferPointer { a in
                out.withUnsafeMutableBufferPointer { h in
                    cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(n), Int32(m), 1, y.baseAddress!, Int32(m),
                                a.baseAddress!, 1, 0, h.baseAddress!, 1)
                }
            }
        }
    }

    /// The surface's speed at every grid point: Y · ȧ. A push needs it to
    /// force the surface along rather than add to what it's already doing.
    func speeds(into out: inout [Float]) {
        let n = basis.pointCount, m = basis.modeCount
        basis.values.withUnsafeBufferPointer { y in
            velocity.withUnsafeBufferPointer { v in
                out.withUnsafeMutableBufferPointer { s in
                    cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(n), Int32(m), 1, y.baseAddress!, Int32(m),
                                v.baseAddress!, 1, 0, s.baseAddress!, 1)
                }
            }
        }
    }

    /// The fastest the surface is moving anywhere, in core radii per second,
    /// read off every `stride`-th grid point (the mesh is even, so a sample
    /// sees the whole drop). The cadence reads it to tell a fast action —
    /// a crater's peak speed, a snap-back — from ordinary motion.
    func fastestSpeed(stride: Int = 16) -> Float {
        let n = basis.pointCount, m = basis.modeCount
        var fastest: Float = 0
        basis.values.withUnsafeBufferPointer { y in
            velocity.withUnsafeBufferPointer { v in
                var i = 0
                while i < n {
                    let row = y.baseAddress! + i * m
                    var sum: Float = 0
                    for k in 0..<m { sum += row[k] * v[k] }
                    fastest = max(fastest, abs(sum))
                    i += stride
                }
            }
        }
        return fastest
    }

    /// The body's offset as drawn (object space): softly limited to
    /// `dropletMaxOffset`, so the drop never jitters out of its window.
    var bodyOffset: SIMD3<Float> {
        let length = simd_length(body)
        guard length > 0 else { return .zero }
        let top = OrbLook.dropletMaxOffset
        return body * (top * tanh(length / top) / length)
    }

    /// The modes' energy, per unit mass: motion plus surface tension's
    /// stretch, Σ ½(ȧ² + ω_l² a²), and the body's on its spring.
    var energy: Double {
        var total = 0.0
        for k in amplitude.indices {
            let a = Double(amplitude[k]), v = Double(velocity[k])
            total += 0.5 * (v * v + Double(omegaSquared.isEmpty ? 0 : omegaSquared[k]) * a * a)
        }
        let w = Double(parameters.bodyFrequency)
        total += 0.5 * Double(simd_length_squared(bodySpeed)) + 0.5 * w * w * Double(simd_length_squared(body))
        return total
    }

    /// Sets one mode directly, for tests.
    func setMode(_ k: Int, amplitude a: Float, velocity v: Float) {
        amplitude[k] = a
        velocity[k] = v
        revision += 1
    }

    /// Sets the body directly, for tests.
    func setBody(_ offset: SIMD3<Float>, speed: SIMD3<Float>) {
        body = offset
        bodySpeed = speed
    }

    // MARK: The basis

    private static var cache: [String: Basis] = [:]
    private static let cacheLock = NSLock()

    /// The harmonics on this grid, built once per grid and shared.
    static func basis(points: [SIMD3<Float>], triangles: [UInt32]) -> Basis {
        let key = "\(points.count)/\(triangles.count)/\(OrbLook.dropletMaxDegree)"
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if let cached = cache[key] { return cached }
        let built = makeBasis(points: points, triangles: triangles, maxDegree: OrbLook.dropletMaxDegree)
        cache[key] = built
        return built
    }

    static func makeBasis(points: [SIMD3<Float>], triangles: [UInt32], maxDegree: Int) -> Basis {
        let n = points.count
        let degrees = (2...maxDegree).flatMap { l in [Int](repeating: l, count: 2 * l + 1) }
        let m = degrees.count
        var values = [Float](repeating: 0, count: n * m)
        var row = [Double](repeating: 0, count: (maxDegree + 1) * (maxDegree + 1))
        for i in 0..<n {
            realHarmonics(points[i], maxDegree: maxDegree, into: &row)
            for k in 0..<m { values[i * m + k] = Float(row[4 + k]) }
        }
        // Each point's share: a third of each spherical triangle round it.
        var area = [Double](repeating: 0, count: n)
        for f in stride(from: 0, to: triangles.count, by: 3) {
            let ia = Int(triangles[f]), ib = Int(triangles[f + 1]), ic = Int(triangles[f + 2])
            let a = SIMD3<Double>(simd_normalize(points[ia])), b = SIMD3<Double>(simd_normalize(points[ib]))
            let c = SIMD3<Double>(simd_normalize(points[ic]))
            let excess = 2 * atan2(abs(simd_dot(a, simd_cross(b, c))), 1 + simd_dot(a, b) + simd_dot(b, c) + simd_dot(c, a))
            for v in [ia, ib, ic] { area[v] += excess / 3 }
        }
        let total = area.reduce(0, +)
        let weights = area.map { Float(total > 0 ? $0 * 4 * .pi / total : 4 * .pi / Double(n)) }
        return Basis(maxDegree: maxDegree, pointCount: n, modeCount: m, degrees: degrees, values: values,
                     weights: weights, x: points.map(\.x), y: points.map(\.y), z: points.map(\.z))
    }

    /// The orthonormal real spherical harmonics at `p` up to `maxDegree`,
    /// index l² + l + m: m > 0 the cos(mφ) ones, m < 0 the sin(|m|φ) ones.
    static func realHarmonics(_ p: SIMD3<Float>, maxDegree lMax: Int, into out: inout [Double]) {
        let u = SIMD3<Double>(simd_normalize(p))
        let ct = u.z, st = max(0, 1 - ct * ct).squareRoot()
        let rxy = (u.x * u.x + u.y * u.y).squareRoot()
        let cp = rxy > 1e-12 ? u.x / rxy : 1, sp = rxy > 1e-12 ? u.y / rxy : 0
        // Normalised associated Legendre functions P̄_l^m, at l(l+1)/2 + m.
        var legendre = [Double](repeating: 0, count: (lMax + 1) * (lMax + 2) / 2)
        func at(_ l: Int, _ m: Int) -> Int { l * (l + 1) / 2 + m }
        legendre[0] = (1 / (4 * Double.pi)).squareRoot()
        if lMax >= 1 {
            for m in 1...lMax {
                legendre[at(m, m)] = -(Double(2 * m + 1) / Double(2 * m)).squareRoot() * st * legendre[at(m - 1, m - 1)]
            }
        }
        for m in 0..<lMax {
            legendre[at(m + 1, m)] = Double(2 * m + 3).squareRoot() * ct * legendre[at(m, m)]
        }
        for m in 0...lMax {
            var l = m + 2
            while l <= lMax {
                let l2 = Double(l * l), m2 = Double(m * m), lm1 = Double((l - 1) * (l - 1))
                let a = ((4 * l2 - 1) / (l2 - m2)).squareRoot()
                let b = ((lm1 - m2) / (4 * lm1 - 1)).squareRoot()
                legendre[at(l, m)] = a * (ct * legendre[at(l - 1, m)] - b * legendre[at(l - 2, m)])
                l += 1
            }
        }
        // cos(mφ), sin(mφ) by the angle-addition recurrence.
        var cosm = [Double](repeating: 1, count: lMax + 1), sinm = [Double](repeating: 0, count: lMax + 1)
        for m in stride(from: 1, through: lMax, by: 1) {
            cosm[m] = cosm[m - 1] * cp - sinm[m - 1] * sp
            sinm[m] = sinm[m - 1] * cp + cosm[m - 1] * sp
        }
        let root2 = 2.0.squareRoot()
        for l in 0...lMax {
            let base = l * l + l
            out[base] = legendre[at(l, 0)]
            if l > 0 {
                for m in 1...l {
                    out[base + m] = root2 * legendre[at(l, m)] * cosm[m]
                    out[base - m] = root2 * legendre[at(l, m)] * sinm[m]
                }
            }
        }
    }
}

// The droplet's look values. They sit here, beside the model, rather than in
// OrbLook.swift, so the droplet prototype stays one file to drop or keep.
extension OrbLook {
    /// The highest shape mode kept: finer detail than ~π/L is never drawn.
    public static let dropletMaxDegree = 14
    /// The droplet's speed (`FluidModel.speed`): below 1 it wobbles slower.
    public static let dropletSpeed: Float = 0.5
    /// The wave grid's speed (`FluidModel.speed`): 1 is its tuning as is.
    public static let wavesSpeed: Float = 1
    /// How much quicker than the wave grid's l = 2 a droplet's squash
    /// rings: a small drop wobbles fast.
    public static let dropletFrequencyScale: Float = 7.3
    /// How much heavier Lamb's damping is than the wave grid's l = 2 damping.
    public static let dropletDampingScale: Float = 1
    /// The whole body's spring back to the middle, as a share of l = 2's
    /// frequency, and its damping as a share of l = 2's: a weak tether.
    public static let dropletBodyFrequency: Float = 0.6
    public static let dropletBodyDamping: Float = 1.2
    /// How much harder a kick (a click or a raindrop) drives the droplet
    /// than the same push would the wave grid, where it lands on one patch
    /// instead of the whole drop.
    public static let dropletKickGain: Float = 14
    /// The same for the steady pushes (tower feet, the slosh): gentler, so
    /// a few working sessions keep it trembling rather than lumpy.
    public static let dropletForceGain: Float = 5
    /// A push narrower than a click (`clickRadius`) is boosted by
    /// (clickRadius / radius)^this into a droplet: its share of the whole
    /// drop is so small that a raindrop would otherwise not show at all.
    /// 2 counts a push by its strength, not its area.
    public static let dropletNarrowPushBoost: Float = 2
    /// How far a droplet's surface may rise or sink (core radii), softly
    /// (the wave grid's is `waveMaxHeight`): a squash of the whole drop
    /// only reads at the silhouette, so it needs more room than a ripple.
    /// One click's dent reaches about 0.18 raw, so the budget sits above
    /// that: a click landing while the last one is still ringing has room to
    /// show. Short of it (0.14), one click filled the drop on its own and the
    /// next one read as nothing.
    public static let dropletMaxHeight: Float = 0.22
    /// How far the body may jitter from the middle (core radii), softly.
    public static let dropletMaxOffset: Float = 0.06
    /// The surface's mean speed (core radii per second, rms over the
    /// sphere) and the body's speed are never pushed past these.
    public static let dropletMaxSpeed: Float = 1.2
    public static let dropletMaxBodySpeed: Float = 0.5
    /// Idle jitter: tiny random kicks on l = 1...3 each step, so a droplet
    /// left alone trembles (core radii per second per √second). 0: still.
    public static let dropletIdleJitter: Float = 0
    /// How much of the idle jitter shoves the whole body.
    public static let dropletJitterBodyShare: Float = 0.5
}
