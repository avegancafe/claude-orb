import Foundation
import simd

/// Turning the orb by hand: drag the ball and it turns under the pointer like
/// a trackball (an arcball), let go mid-swipe and it keeps turning (a fling)
/// until friction stops it, and then the automatic spin eases back in.
///
/// All of it is a rotation in view space (`rotation`) on top of the
/// automatic spin and tilt (`OrbRenderer.modelMatrix(…, rotation:)`). It only
/// ever builds on itself, so letting go never snaps or unwinds the orb. While
/// a drag holds and the fling runs down, the automatic spin is held
/// (`spinRate` 0) so the point under the pointer stays put; after release it
/// eases back to full speed.
///
/// Points are in the orb's view units: x right, y up, 1 the core sphere's
/// radius, origin at the ball's centre.
public struct OrbSpin: Equatable, Sendable {
    /// The user's turn, in view space.
    public private(set) var rotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    /// The fling's angular velocity, in view space (radians per second);
    /// zero while dragging and once it has run down.
    public private(set) var velocity: SIMD3<Float> = .zero
    /// How fast the automatic spin runs, 0...1 (`OrbClock.tick`'s `spinRate`).
    public private(set) var spinRate: Double = 1
    /// The user's turn's angular acceleration just now, view space (radians
    /// per second squared), smoothed and capped: what sloshes the fluid.
    public private(set) var acceleration: SIMD3<Float> = .zero

    struct Drag: Equatable, Sendable {
        var start: SIMD3<Float>
        var rotationAtStart: simd_quatf
        /// Recent (time, rotation) samples, for the fling's speed.
        var samples: [Sample]
    }
    struct Sample: Equatable, Sendable {
        var time: Double
        var rotation: simd_quatf
    }
    private(set) var drag: Drag?
    /// When the last drag ended; nil while dragging or before any.
    private var releasedAt: Double?
    private var time: Double?
    /// The user's turn's angular velocity at the last `advance` (view space).
    private var lastOmega: SIMD3<Float> = .zero

    public init() {}

    public var isDragging: Bool { drag != nil }

    /// How fast the user's turn is going just now (radians per second): the
    /// drag's or the fling's, not the automatic spin's.
    public var turnSpeed: Float { simd_length(lastOmega) }

    /// The point on the core sphere's near side under view point `p`; off the
    /// ball, the nearest point on its rim.
    public static func arcballPoint(_ p: SIMD2<Float>) -> SIMD3<Float> {
        let r2 = simd_length_squared(p)
        if r2 >= 1 { return SIMD3(simd_normalize(p), 0) }
        return SIMD3(p, (1 - r2).squareRoot())
    }

    /// A drag starts at view point `p`.
    public mutating func begin(at p: SIMD2<Float>, time: Double) {
        velocity = .zero
        releasedAt = nil
        spinRate = 0
        drag = Drag(start: Self.arcballPoint(p), rotationAtStart: rotation,
                    samples: [Sample(time: time, rotation: rotation)])
    }

    /// The pointer moved to `p`: the surface point grabbed at the start is
    /// turned to sit under it. Built from the drag's start each time, so it
    /// never drifts.
    public mutating func move(to p: SIMD2<Float>, time: Double) {
        guard var current = drag else { return }
        let turn = simd_quatf(from: current.start, to: Self.arcballPoint(p))
        rotation = simd_normalize(turn * current.rotationAtStart)
        current.samples.append(Sample(time: time, rotation: rotation))
        current.samples.removeAll { time - $0.time > OrbLook.flingWindow * 2 }
        drag = current
    }

    /// The drag ended at `time`: it carries on at the speed of its last
    /// moments (if the pointer was still moving), then runs down.
    public mutating func end(time: Double) {
        guard let current = drag else { return }
        drag = nil
        releasedAt = time
        velocity = .zero
        // The turn over the last `flingWindow`; nothing if the pointer sat still.
        let recent = current.samples.filter { time - $0.time <= OrbLook.flingWindow }
        if let first = recent.first, let last = recent.last, last.time > first.time {
            let delta = simd_normalize(last.rotation * first.rotation.inverse)
            let angle = delta.angle
            let span = Float(max(last.time - first.time, 1e-3))
            if angle > 1e-4, time - last.time < OrbLook.flingWindow {
                let speed = min(angle / span, OrbLook.flingMaxSpeed)
                velocity = simd_normalize(delta.axis) * speed
            }
        }
    }

    /// Runs the fling and the spin's ease-back to `time`, and works out the
    /// turn's angular acceleration for the fluid.
    public mutating func advance(to time: Double) {
        let dt = self.time.map { time - $0 } ?? 0
        self.time = time
        guard dt > 0, dt < 1 else { return }

        // The fling: turn on, slowing with friction.
        let speed = simd_length(velocity)
        if speed > 0 {
            let step = simd_quatf(angle: speed * Float(dt), axis: velocity / speed)
            rotation = simd_normalize(step * rotation)
            velocity *= Float(exp(-dt / OrbLook.flingFriction))
            if simd_length(velocity) < OrbLook.flingStopSpeed { velocity = .zero }
        }

        // The spin: held while dragging, easing back in after release.
        if let releasedAt {
            let x = min(max((time - releasedAt) / OrbLook.spinEaseBack, 0), 1)
            spinRate = x * x * (3 - 2 * x)
        } else if drag != nil {
            spinRate = 0
        }

        // The user's own turn's acceleration (never the automatic spin's):
        // from the drag's recent speed, or the fling's.
        var omega = velocity
        if let current = drag, current.samples.count >= 2 {
            let a = current.samples[current.samples.count - 2], b = current.samples[current.samples.count - 1]
            if b.time > a.time, time - b.time < OrbLook.flingWindow {
                let delta = simd_normalize(b.rotation * a.rotation.inverse)
                if delta.angle > 1e-5 { omega = simd_normalize(delta.axis) * delta.angle / Float(b.time - a.time) }
            }
        }
        var raw = (omega - lastOmega) / Float(dt)
        lastOmega = omega
        let size = simd_length(raw)
        if size > OrbLook.spinMaxAcceleration { raw *= OrbLook.spinMaxAcceleration / size }
        let k = Float(1 - exp(-dt / OrbLook.spinAccelerationSmoothing))
        acceleration += (raw - acceleration) * k
        if simd_length(acceleration) < 1e-4 { acceleration = .zero }
    }
}
