import Foundation
import simd

/// The orb's fluid: a damped wave field over the sphere, and the towers that
/// magnets pull up out of it.
///
/// The surface is a height field on the points of a coarse icosphere (the
/// wave grid), stepped at a fixed rate:
///
///     h_tt = c²∇²h − γ·h_t − k·h + forcing
///
/// Nothing forces it on its own, so with nothing happening it settles flat.
/// The forcing comes from the towers: each is a damped spring chasing its
/// magnet's pull (`Mark.target(at:)`), and as it moves it pushes the fluid
/// round its foot: rising draws the ring in, dropping pushes it out. So a
/// magnet appearing, being yanked, fluttering or vanishing (the snap-back)
/// sends waves across the surface, sized by how fast the tower moved.
///
/// Unlike the rest of the renderer this keeps state from frame to frame, so
/// it has a few rules:
/// - asking for the time it's already at changes nothing;
/// - going back in time, or a gap longer than `waveMaxCatchUp` (a sleep,
///   the orb hidden), starts again at rest: flat, every tower standing still
///   at its pull;
/// - towers there when it starts stand at rest; a magnet that appears later
///   pulls its tower up from the flat surface.
public final class OrbFluid {
    /// The wave grid: points (unit vectors), and each one's neighbours.
    let points: [SIMD3<Float>]
    private let neighbourStart: [Int32]
    private let neighbours: [Int32]
    /// 1 / each point's neighbour count.
    private let inverseDegree: [Float]
    /// The push from the towers this step, per point; reused between steps.
    private var force: [Float]
    /// The grid's average spacing, in radians.
    let spacing: Float
    /// The render mesh's points past the wave grid's, and the two wave-grid
    /// points each lies between.
    private let renderParents: [SIMD2<UInt32>]
    /// The wave grid's triangles, for the droplet's quadrature weights.
    private let gridTriangles: [UInt32]

    /// Wave heights and their speeds, per wave-grid point.
    private(set) var height: [Float]
    private var speed: [Float]
    /// The time the fluid has been stepped to, in seconds since the reference
    /// date; nil until the first `advance`.
    public private(set) var time: Double?

    public var motion: OrbTheme.Motion
    /// Which model moves the surface (`FluidModel`): the wave grid, or a
    /// droplet's shape modes (`OrbDroplet`). Switching starts the surface
    /// again at rest; the towers carry on.
    public var model: FluidModel = .waves {
        didSet { if model != oldValue { switchSurface() } }
    }
    /// The droplet, while `model` is `.droplet`.
    private var droplet: OrbDroplet?
    /// The droplet's idle jitter (`OrbLook.dropletIdleJitter`); nothing in
    /// the wave grid.
    public var idleJitter: Float = OrbLook.dropletIdleJitter {
        didSet { droplet?.idleJitter = idleJitter }
    }
    private var towers: [String: Tower] = [:]

    /// One tower: a spring chasing its magnet's pull, and where its foot pushes.
    struct Tower {
        var mark: Mark
        /// Height above the surface (core radii) and its upward speed.
        var height: Float
        var speed: Float
        /// The latest question already yanked for.
        var lastYank: Double
        /// How much its magnet's pull is stretched: easing to
        /// `waitingStretch` while its session waits, back to 1 after.
        var stretch: Float = 1
        /// The wave-grid points round its foot, and how much each is pushed.
        var foot: [(index: Int32, weight: Float)]
    }

    /// - Parameter renderLevels: the render mesh's icosphere; its level
    ///   `OrbLook.waveGridSubdivisions` is the wave grid.
    public init(renderLevels levels: OrbMesh.Levels, motion: OrbTheme.Motion) {
        let level = min(OrbLook.waveGridSubdivisions, levels.indices.count - 1)
        let count = levels.vertexCounts[level]
        points = Array(levels.positions.prefix(count))
        var sets = [Set<Int32>](repeating: [], count: count)
        let indices = levels.indices[level]
        var total: Float = 0, edges = 0
        for f in stride(from: 0, to: indices.count, by: 3) {
            let t = [Int32(indices[f]), Int32(indices[f + 1]), Int32(indices[f + 2])]
            for (a, b) in [(t[0], t[1]), (t[1], t[2]), (t[2], t[0])] {
                if sets[Int(a)].insert(b).inserted {
                    total += acos(min(simd_dot(points[Int(a)], points[Int(b)]), 1))
                    edges += 1
                }
                sets[Int(b)].insert(a)
            }
        }
        spacing = total / Float(max(edges, 1))
        var start: [Int32] = [0]
        var list: [Int32] = []
        for set in sets {
            list += set.sorted()
            start.append(Int32(list.count))
        }
        neighbourStart = start
        neighbours = list
        inverseDegree = sets.map { 1 / Float(max($0.count, 1)) }
        force = [Float](repeating: 0, count: count)
        renderParents = Array(levels.parents.dropFirst(count - 12))
        gridTriangles = indices
        height = [Float](repeating: 0, count: count)
        speed = [Float](repeating: 0, count: count)
        self.motion = motion
    }

    // MARK: Stepping

    /// Steps the fluid to `time` (seconds since the reference date) with
    /// these marks, at the fixed `waveStepRate`.
    public func advance(to time: Double, marks: [Mark]) {
        guard let now = self.time, time >= now, time - now <= OrbLook.waveMaxCatchUp else {
            reset(at: time, marks: marks)
            return
        }
        sync(marks, at: now)
        let dt = 1 / OrbLook.waveStepRate
        var t = now
        while t + dt <= time + 1e-9 {
            t += dt
            step(dt: Float(dt), at: t)
        }
        self.time = t
    }

    /// Flat, still, every tower at rest at its pull.
    private func reset(at time: Double, marks: [Mark]) {
        for i in height.indices {
            height[i] = 0
            speed[i] = 0
        }
        towers = [:]
        lingering = []
        droplet?.reset()
        lag = .zero
        lagSpeed = .zero
        impacts = []
        for mark in marks {
            towers[mark.sessionID] = makeTower(mark, at: time, height: mark.target(at: time) * Self.stretch(of: mark))
        }
        self.time = time
    }

    /// New marks get a tower rising from the surface. A tower whose mark
    /// has gone (a short session's done mark leaves too small a valley to
    /// be drawn) loses its magnet but lingers, snapping back, until it has
    /// settled; then it's dropped.
    private func sync(_ marks: [Mark], at time: Double) {
        var seen = Set<String>()
        for mark in marks {
            seen.insert(mark.sessionID)
            if towers[mark.sessionID] != nil {
                towers[mark.sessionID]!.mark = mark
            } else {
                towers[mark.sessionID] = makeTower(mark, at: time, height: 0)
            }
        }
        lingering = []
        for id in towers.keys where !seen.contains(id) {
            let tower = towers[id]!
            if abs(tower.height) > 1e-3 || abs(tower.speed) > 1e-3 {
                towers[id]!.mark.ended = true
                lingering.insert(id)
            } else {
                towers[id] = nil
            }
        }
    }

    /// Towers whose marks are gone, still snapping back.
    private var lingering: Set<String> = []

    /// Marks for the towers still snapping back after their own marks went,
    /// magnet off, for the renderer to draw until they settle.
    public var lingeringMarks: [Mark] {
        lingering.sorted().compactMap { towers[$0]?.mark }
    }

    private func makeTower(_ mark: Mark, at time: Double, height: Float) -> Tower {
        // Questions already asked by now don't yank again.
        let lastYank = mark.questionTimes.filter { $0 <= time }.max() ?? -.infinity
        let ringRadius = OrbLook.towerWidth * OrbLook.footRingRadius
        let reach = cos(min(ringRadius + 3 * OrbLook.footRingWidth, .pi))
        var foot: [(Int32, Float)] = []
        for (i, p) in points.enumerated() {
            let c = simd_dot(p, mark.anchor)
            guard c >= reach else { continue }
            let x = (acos(min(c, 1)) - ringRadius) / OrbLook.footRingWidth
            foot.append((Int32(i), exp(-x * x)))
        }
        return Tower(mark: mark, height: height, speed: 0, lastYank: lastYank, stretch: Self.stretch(of: mark), foot: foot)
    }

    /// The stretch a tower eases towards: `waitingStretch` while its session
    /// waits (with its magnet on), 1 otherwise.
    static func stretch(of mark: Mark) -> Float {
        mark.liveState == .waiting && mark.hasMagnet ? OrbLook.waitingStretch : 1
    }

    /// `stretch` one step of `dt` closer to `goal`: up over
    /// `waitingStretchEaseIn`, back down over `waitingStretchEaseOut`.
    static func eased(_ stretch: Float, towards goal: Float, dt: Float) -> Float {
        let tau = Float(goal > stretch ? OrbLook.waitingStretchEaseIn : OrbLook.waitingStretchEaseOut)
        return stretch + (goal - stretch) * (1 - exp(-dt / tau))
    }

    /// The spring frequency of a tower, fixed per session around the theme's.
    func frequency(of mark: Mark) -> Float {
        motion.magnetFrequency * (1 + OrbLook.magnetFrequencySpread * sin(mark.phase * 3.7))
    }

    private func step(dt: Float, at t: Double) {
        let n = height.count
        for i in 0..<n { force[i] = 0 }
        // Towers: each spring chases its magnet's pull; a new question yanks
        // it upwards; its speed pushes the fluid round its foot.
        for id in towers.keys {
            var tower = towers[id]!
            let mark = tower.mark
            let omega = frequency(of: mark)
            if let question = mark.questionTimes.filter({ $0 > tower.lastYank && $0 <= t }).max() {
                if mark.hasMagnet {
                    tower.speed += OrbLook.questionYank * omega * max(mark.pull, OrbLook.towerMinHeight)
                }
                tower.lastYank = question
            }
            tower.stretch = Self.eased(tower.stretch, towards: Self.stretch(of: mark), dt: dt)
            let target = mark.target(at: t) * tower.stretch
            let accel = omega * omega * (target - tower.height) - 2 * motion.magnetDamping * omega * tower.speed
            tower.speed += dt * accel
            tower.height += dt * tower.speed
            let push = -OrbLook.footCoupling * tower.speed
            for (index, weight) in tower.foot { force[Int(index)] += push * weight }
            towers[id] = tower
        }

        // Raindrops landing this step, and clicks since the last one.
        if motion.raindropStrength > 0 {
            for drop in Raindrops(interval: motion.raindropInterval).drops(after: t - Double(dt), through: t) {
                push(at: drop.direction, strength: motion.raindropStrength, radius: OrbLook.raindropRadius)
            }
        }
        // Each click is a rock: the crater, its jet, then the rest of the
        // ring train, all on the fluid's clock from the first step after the
        // click, so on Cel (stepped on twos) each lands on a pose.
        for b in bursts.indices {
            let burst = bursts[b]
            let start = burst.start ?? t
            if burst.start == nil, motion.clickBodyWobble > 0 {
                impacts.append(Impact(direction: simd_normalize(burst.impulse.direction), share: burst.impulse.share, time: t))
            }
            bursts[b].start = start
            let size = Self.rockSize(burst.impulse.share)
            let strength = motion.clickStrength * burst.impulse.share
            for pulse in Self.rockPulses(gap: motion.clickPulseGap) {
                let at = start + pulse.at
                guard at > t - Double(dt) + 1e-9, at <= t + 1e-9 else { continue }
                push(at: burst.impulse.direction, strength: strength * pulse.share,
                     radius: OrbLook.clickRadius * size * pulse.radius, forcing: pulse.forcing)
            }
        }
        let last = Self.rockPulses(gap: motion.clickPulseGap).map(\.at).max() ?? 0
        bursts.removeAll { $0.start.map { $0 + last <= t + 1e-9 } ?? false }
        impacts.removeAll { t - $0.time > 6 * motion.bodyWobbleDecay }

        // Turning the orb by hand: the surface tilts against the turn's
        // acceleration, piling up on the trailing side (a sideways slosh, as
        // in a bowl you shove), and the towers' tips lag behind on a spring.
        let alpha = turnAcceleration
        if simd_length_squared(alpha) > 0 || simd_length_squared(lag) > 0 || simd_length_squared(lagSpeed) > 0 {
            let tilt = -motion.slosh * simd_cross(alpha, towardViewer)
            if simd_length_squared(tilt) > 0 {
                for i in 0..<n { force[i] += simd_dot(points[i], tilt) }
            }
            let w = motion.towerLagFrequency
            let lagAccel = -w * w * lag - 2 * motion.towerLagDamping * w * lagSpeed - motion.towerLag * alpha
            lagSpeed += dt * lagAccel
            lag += dt * lagSpeed
            if simd_length(lag) < 1e-6, simd_length(lagSpeed) < 1e-6, simd_length_squared(alpha) == 0 {
                lag = .zero
                lagSpeed = .zero
            }
        }

        // A droplet takes this step's forcing into its modes instead.
        if let droplet {
            droplet.step(dt: dt, time: t, motion: motion, force: force)
            return
        }

        // The wave equation, semi-implicit Euler: speeds first, then heights.
        // Raw pointers and plain loops: this runs 60 times a second, and in
        // debug builds (the tests) ranges and checked subscripts cost far more.
        let c = motion.waveSpeed * FluidModel.waves.speed, c2 = c * c
        let laplace = 4 / (spacing * spacing)
        let gamma = motion.waveDamping, k = motion.waveStiffness
        height.withUnsafeMutableBufferPointer { hb in
            speed.withUnsafeMutableBufferPointer { vb in
                neighbourStart.withUnsafeBufferPointer { sb in
                    neighbours.withUnsafeBufferPointer { lb in
                        inverseDegree.withUnsafeBufferPointer { db in
                            force.withUnsafeBufferPointer { fb in
                                let h = hb.baseAddress!, v = vb.baseAddress!, start = sb.baseAddress!
                                let list = lb.baseAddress!, degree = db.baseAddress!, f = fb.baseAddress!
                                var i = 0
                                while i < n {
                                    var j = Int(start[i])
                                    let end = Int(start[i + 1])
                                    var sum: Float = 0
                                    while j < end {
                                        sum += h[Int(list[j])]
                                        j += 1
                                    }
                                    let lap = laplace * (sum * degree[i] - h[i])
                                    v[i] += dt * (c2 * lap - gamma * v[i] - k * h[i] + f[i])
                                    i += 1
                                }
                                i = 0
                                while i < n {
                                    h[i] += dt * v[i]
                                    i += 1
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// A sharp push round `direction` in `strength`'s direction (negative is
    /// upward): the surface's speed there changes by up to `strength`,
    /// falling off over `radius`. A `forcing` push — a rock's crater — sets
    /// the surface's speed to at least that, whatever it was doing: an
    /// impulse into a surface that is already ringing cancels as often as it
    /// adds, so a click landing while the last one's crater rebounds moved
    /// nothing at all. `pushMaxSpeed` caps any one push either way. It moves
    /// only the bare surface: a push aimed inside a mark's clearance slides
    /// out to the clearance's edge, so a click beside a tower still pokes —
    /// there, on the bare surface next to it — rather than doing nothing at
    /// all, and the fade below keeps it off the mark's own ground.
    private func push(at direction: SIMD3<Float>, strength: Float, radius: Float, forcing: Bool = false) {
        let reach = cos(min(3 * radius, .pi))
        let clear = OrbLook.markClearance
        let anchors = towers.values.map(\.mark.anchor)
        let centre = Self.clearOfMarks(simd_normalize(direction), anchors: anchors, clearance: clear)
        // A narrow push (a raindrop) moves a whole droplet hardly at all;
        // it's boosted so it still jostles it (`dropletNarrowPushBoost`).
        let dropletBoost = max(1, pow(OrbLook.clickRadius / radius, OrbLook.dropletNarrowPushBoost))
        if droplet != nil { syncDropletSpeeds() }
        for i in points.indices {
            let c = simd_dot(points[i], centre)
            guard c >= reach else { continue }
            let x = acos(min(c, 1)) / radius
            var weight = exp(-x * x)
            for anchor in anchors {
                let a = acos(min(max(simd_dot(points[i], anchor), -1), 1))
                weight *= Self.smoothstep(clear, clear * OrbLook.markClearanceFade, a)
            }
            if forcing {
                // The impact itself forces the surface along: whatever it was
                // doing, it moves in the push's direction at least this fast.
                // Adding to a surface that is already ringing cancels as
                // often as it adds, which is how a click came to do nothing
                // at all on the wrong phase of the last one.
                let target = -min(strength * weight, OrbLook.pushMaxSpeed)
                if let droplet {
                    let delta = target - speed[i]
                    if delta * target > 0 { droplet.kick(point: i, by: delta * dropletBoost) }
                    continue
                }
                speed[i] = target < 0 ? min(speed[i], target) : max(speed[i], target)
                continue
            }
            // The rings an impact throws out, and raindrops, ride on top of
            // what the surface is already doing, up to `pushMaxSpeed`.
            if let droplet {
                droplet.kick(point: i, by: -strength * weight * dropletBoost)
                continue
            }
            let pushed = speed[i] - strength * weight
            speed[i] = strength >= 0
                ? max(pushed, min(speed[i], -OrbLook.pushMaxSpeed))
                : min(pushed, max(speed[i], OrbLook.pushMaxSpeed))
        }
    }

    static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = min(max((x - edge0) / (edge1 - edge0), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// `direction`, slid out of every anchor's `clearance` cone: the nearest
    /// point on the cone's edge, along the great circle through the anchor
    /// and the direction. An anchor it's already clear of leaves it alone.
    /// Sliding clear of one can carry it into another, so a few passes.
    static func clearOfMarks(_ direction: SIMD3<Float>, anchors: [SIMD3<Float>], clearance: Float) -> SIMD3<Float> {
        var out = direction
        for _ in 0..<3 {
            var moved = false
            for anchor in anchors {
                guard acos(min(max(simd_dot(out, anchor), -1), 1)) < clearance else { continue }
                let axis = simd_cross(anchor, out)
                let sideways = simd_length_squared(axis) > 1e-12
                    ? simd_normalize(axis)
                    : simd_normalize(simd_cross(anchor, abs(anchor.x) < 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)))
                // A hair past the edge, so it isn't read as inside it again.
                let edge = clearance * 1.001
                out = simd_normalize(anchor * cos(edge) + simd_cross(sideways, anchor) * sin(edge))
                moved = true
            }
            if !moved { break }
        }
        return out
    }

    /// The user's turn of the orb: its angular acceleration and the direction
    /// towards the viewer, both in object space (`setTurn`).
    private var turnAcceleration: SIMD3<Float> = .zero
    private var towardViewer: SIMD3<Float> = [0, 0, 1]
    /// How far the towers' tips lag behind the turn (a small rotation, object
    /// space) and how fast that lag is changing.
    private var lag: SIMD3<Float> = .zero
    private var lagSpeed: SIMD3<Float> = .zero

    /// The user's turn of the orb, for the next steps: its angular
    /// acceleration and the direction towards the viewer, in object space.
    /// Only the turn by hand, never the automatic spin, which is steady.
    public func setTurn(acceleration: SIMD3<Float>, towardViewer: SIMD3<Float>) {
        turnAcceleration = acceleration
        self.towardViewer = simd_length_squared(towardViewer) > 0 ? simd_normalize(towardViewer) : [0, 0, 1]
    }

    /// How far a tower's tip at `anchor` lags behind the turn, across the
    /// anchor (object space): it trails the way the surface just moved, then
    /// springs back.
    public func towerLag(at anchor: SIMD3<Float>) -> SIMD3<Float> {
        simd_cross(lag, simd_normalize(anchor))
    }

    /// Clicks' bursts still to land: where, how hard (a share of the
    /// theme's `clickStrength`), and when the first pulse went in (nil until
    /// the next step).
    struct Burst {
        var impulse: ClickRipple.Impulse
        var start: Double?
    }
    private var bursts: [Burst] = []

    /// Recent impacts, for the body's wobble.
    struct Impact {
        var direction: SIMD3<Float>
        var share: Float
        var time: Double
    }
    private var impacts: [Impact] = []

    /// The whole body's squash just now, in object space: each recent impact
    /// squashes it along the impact's axis (bulging round the middle, so it
    /// keeps its volume), then it wobbles back. Identity for a theme without
    /// `clickBodyWobble`, or with nothing recent.
    public func bodySquash() -> simd_float3x3 {
        // A droplet squashes in its own l = 2 mode instead.
        guard droplet == nil, let now = time, motion.clickBodyWobble > 0 else { return matrix_identity_float3x3 }
        var out = simd_float3x3(0)
        var total: Float = 0
        for impact in impacts where now >= impact.time {
            let age = now - impact.time
            let swing = exp(-age / motion.bodyWobbleDecay) * sin(2 * .pi * motion.bodyWobbleRate * age)
            let a = -motion.clickBodyWobble * impact.share * Float(swing)
            let d = impact.direction
            let axis = simd_float3x3(columns: (d * d.x, d * d.y, d * d.z))
            out += a * (1.5 * axis - 0.5 * matrix_identity_float3x3)
            total += abs(a)
        }
        if total > OrbLook.bodyWobbleMax { out *= OrbLook.bodyWobbleMax / total }
        return matrix_identity_float3x3 + out
    }

    /// One push of a rock's impact: when (seconds after it), how hard (a
    /// share of the crater's push; negative pushes up) and how wide (a share
    /// of the crater's radius).
    struct RockPulse: Equatable {
        var at: Double
        var share: Float
        var radius: Float
        /// Whether this push is the impact itself — the crater — rather
        /// than the jet springing back out of it or one of the rings it
        /// throws out. The crater forces the surface along; everything after
        /// it rides on top of what the surface is already doing.
        var forcing: Bool = false
    }

    /// A rock's pushes, in time order: the crater, the jet out of it, and
    /// the rest of the ring train `gap` apart.
    static func rockPulses(gap: Double) -> [RockPulse] {
        var pulses = [RockPulse(at: 0, share: OrbLook.clickPulses[0], radius: 1, forcing: true),
                      RockPulse(at: OrbLook.clickJetDelay, share: -OrbLook.clickJetShare,
                                radius: OrbLook.clickJetRadius)]
        for (k, share) in OrbLook.clickPulses.enumerated().dropFirst() {
            pulses.append(RockPulse(at: Double(k) * gap, share: share, radius: 1))
        }
        return pulses.sorted { $0.at < $1.at }
    }

    /// How big a rock a press at `share` (of `clickStrength`) drops, as a
    /// multiple of `clickRadius`: a pebble for the lightest touch, a big rock
    /// for a force click.
    static func rockSize(_ share: Float) -> Float {
        min(max(share.squareRoot(), OrbLook.clickRockSizes.lowerBound), OrbLook.clickRockSizes.upperBound)
    }

    /// A click: a rock dropped at `impulse.direction` (see `rockPulses`),
    /// its crater punched in on the next step. Pressure and the force-click
    /// boost (in `impulse.share`) set the rock's size and weight, for the
    /// whole impact.
    public func poke(_ impulse: ClickRipple.Impulse) {
        bursts.append(Burst(impulse: impulse, start: nil))
    }

    // MARK: Reading it

    /// A tower's height as drawn: softly limited, so a pile-up of bounces
    /// stays in view and a snap-back dips only a little below the surface.
    public func towerHeight(_ sessionID: String) -> Float {
        guard let tower = towers[sessionID] else { return 0 }
        return Self.limited(tower.height, stretch: tower.stretch)
    }

    /// A tower's upward speed, in core radii per second.
    public func towerSpeed(_ sessionID: String) -> Float { towers[sessionID]?.speed ?? 0 }

    /// Unchanged up to three quarters of each limit, then easing into it.
    /// The top limit grows with the tower's `stretch`.
    static func limited(_ height: Float, stretch: Float = 1) -> Float {
        func soft(_ x: Float, _ limit: Float) -> Float {
            let knee = 0.75 * limit
            return x <= knee ? x : knee + (limit - knee) * tanh((x - knee) / (limit - knee))
        }
        let top = OrbLook.towerHeightLimit(stretch: stretch)
        return height >= 0 ? soft(height, top) : -soft(-height, OrbLook.towerDipLimit)
    }

    /// The wave height at every render-mesh point, softly limited to
    /// `waveMaxHeight`: wave-grid points first, then each finer point
    /// halfway between its parents.
    public func renderHeights() -> [Float] {
        syncDroplet()
        let top = surfaceLimit
        var out = height.map { top * tanh($0 / top) }
        out.reserveCapacity(height.count + renderParents.count)
        for parents in renderParents {
            out.append((out[Int(parents.x)] + out[Int(parents.y)]) / 2)
        }
        return out
    }

    /// The waves' energy: motion, stiffness and stretch, summed over the grid.
    public var energy: Double {
        if let droplet { return droplet.energy }
        let c2 = Double(motion.waveSpeed * FluidModel.waves.speed * motion.waveSpeed * FluidModel.waves.speed)
        let ell2 = Double(spacing * spacing)
        var total = 0.0
        for i in height.indices {
            let h = Double(height[i]), v = Double(speed[i])
            total += 0.5 * v * v + 0.5 * Double(motion.waveStiffness) * h * h
            for j in Int(neighbourStart[i])..<Int(neighbourStart[i + 1]) {
                let d = Double(height[Int(neighbours[j])]) - h
                total += 0.25 * c2 * d * d / ell2 / 3
            }
        }
        return total
    }

    /// Energy-weighted mean angle (radians) from `point` of the waves'
    /// motion: how far out from there they have spread.
    func spread(from point: SIMD3<Float>) -> Double {
        var weighted = 0.0, total = 0.0
        for i in height.indices {
            let e = Double(speed[i] * speed[i]) + Double(motion.waveStiffness * height[i] * height[i])
            weighted += e * Double(acos(min(max(simd_dot(points[i], point), -1), 1)))
            total += e
        }
        return total > 0 ? weighted / total : 0
    }

    /// The wave height over a rest-frame direction: the nearest wave-grid
    /// point's, softly limited as drawn.
    public func waveHeight(at direction: SIMD3<Float>) -> Float {
        syncDroplet()
        var best = 0, bestDot = -Float.infinity
        for (i, p) in points.enumerated() {
            let d = simd_dot(p, direction)
            if d > bestDot { bestDot = d; best = i }
        }
        let top = surfaceLimit
        return top * tanh(height[best] / top)
    }

    /// Recent rocks' landings: where, how hard, and when.
    var recentImpacts: [JellyChunks.Impact] {
        impacts.map { JellyChunks.Impact(direction: $0.direction, share: $0.share, time: $0.time) }
    }

    /// The whole body's offset from the middle just now (object space): a
    /// droplet's l = 1 jitter, which everything on it rides along with.
    /// Zero for the wave grid.
    public func bodyOffset() -> SIMD3<Float> { droplet?.bodyOffset ?? .zero }

    /// How far the surface may rise or sink, softly: a droplet's whole-body
    /// squash reaches further than a wave's crest.
    var surfaceLimit: Float { droplet == nil ? OrbLook.waveMaxHeight : OrbLook.dropletMaxHeight }

    /// The droplet, for tests.
    var dropletModel: OrbDroplet? { droplet }

    /// Copies a droplet's surface into the wave grid's heights, which every
    /// reading of the surface goes through.
    private func syncDroplet() {
        guard let droplet, droplet.revision != syncedRevision else { return }
        droplet.heights(into: &height)
        syncedRevision = droplet.revision
    }

    /// The droplet's surface speeds, into `speed`, for a push to force the
    /// surface along: only when the modes have moved since the last one.
    private func syncDropletSpeeds() {
        guard let droplet, droplet.revision != syncedSpeedRevision else { return }
        droplet.speeds(into: &speed)
        syncedSpeedRevision = droplet.revision
    }
    private var syncedSpeedRevision = -1

    /// The fastest the surface is moving anywhere, in core radii per second:
    /// what `OrbCadence` reads to tell a fast action (ones, where twos would
    /// strobe) from ordinary motion (twos). A droplet reads its modes'
    /// surface speed directly; the wave grid, its speed field.
    public var fastestSpeed: Float {
        if let droplet { return droplet.fastestSpeed() }
        var fastest: Float = 0
        for v in speed { fastest = max(fastest, abs(v)) }
        return fastest
    }
    private var syncedRevision = -1

    /// A new model starts from rest: flat, still, the body in the middle.
    private func switchSurface() {
        for i in height.indices {
            height[i] = 0
            speed[i] = 0
        }
        droplet = model == .droplet ? OrbDroplet(points: points, triangles: gridTriangles) : nil
        droplet?.idleJitter = idleJitter
        syncedRevision = -1
        syncedSpeedRevision = -1
    }

    /// Starts again at rest at the next `advance`, whatever the time: for
    /// when the marks first arrive, so sessions already open stand still.
    public func restart() { time = nil }

    /// Sets the waves directly, for tests.
    func setWaves(height newHeight: [Float], speed newSpeed: [Float]) {
        height = newHeight
        speed = newSpeed
    }
}
