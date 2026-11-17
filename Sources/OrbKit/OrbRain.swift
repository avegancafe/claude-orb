import Foundation
import simd

/// Raindrops: small impacts on the fluid every few seconds, at semi-random
/// moments and places. Each is a quick downward push (an impulse) that dents
/// the surface and sends rings out through the wave simulation.
///
/// One drop per `interval`-long slot, landing anywhere in the slot's first
/// `jitter` seconds, so the gaps run from `interval − jitter` to
/// `interval + jitter`. Any stretch of time can be asked for: nothing is
/// remembered, and a restart doesn't replay old drops.
public struct Raindrops: Equatable, Sendable {
    public var interval: Double
    public var jitter: Double
    public var seed: UInt64

    public init(interval: Double, jitter: Double = OrbLook.raindropJitter, seed: UInt64 = 0x5241_494E) {
        self.interval = interval
        self.jitter = min(jitter, interval * 0.9)
        self.seed = seed
    }

    /// One raindrop: when it lands and where (a unit vector in the orb's own space).
    public struct Drop: Equatable, Sendable {
        public var time: Double
        public var direction: SIMD3<Float>
    }

    func drop(inSlot slot: Int) -> Drop {
        var rng = SplitMix64(seed: seed ^ (UInt64(bitPattern: Int64(slot)) &* 0x9E37_79B9_7F4A_7C15))
        let offset = (Double(rng.nextSigned()) + 1) / 2 * jitter
        // Uniform on the sphere.
        let z = rng.nextSigned()
        let angle = rng.nextSigned() * .pi
        let r = (1 - z * z).squareRoot()
        return Drop(time: Double(slot) * interval + offset, direction: SIMD3(r * cos(angle), r * sin(angle), z))
    }

    /// Every drop landing after `start` and at or before `end`.
    public func drops(after start: Double, through end: Double) -> [Drop] {
        guard interval > 0, end > start else { return [] }
        let first = Int((start / interval).rounded(.down)) - 1
        let last = Int((end / interval).rounded(.down))
        return (first...last).map(drop(inSlot:)).filter { $0.time > start && $0.time <= end }
    }
}

/// The click ripple: a press on the bare surface drops a rock there, sized
/// by how hard you press.
///
/// It falls when the button comes up, never while it's held: a press that
/// turns into a drag (which turns the orb, or with cmd moves the window)
/// drops nothing. A press on a tower wiggles it instead, and never
/// ripples. The rock is as big as the firmest the press got.
///
/// Strength, as a share of the theme's `clickStrength`:
/// - Force Touch trackpads report pressure (0...1) while the button is down:
///   from `clickLightShare` at the lightest to 1 at the firmest, and a force
///   click (stage 2) multiplies it by `forceClickBoost`;
/// - mice report no pressure, so they get a fixed `clickMouseShare`.
public struct ClickRipple: Equatable, Sendable {
    /// An impulse to give the fluid: where, and how hard (a share of the
    /// theme's `clickStrength`).
    public struct Impulse: Equatable, Sendable {
        public var direction: SIMD3<Float>
        public var share: Float

        public init(direction: SIMD3<Float>, share: Float) {
            self.direction = direction
            self.share = share
        }
    }

    struct Press: Equatable {
        var direction: SIMD3<Float>
        /// The firmest pressure and stage reported, once the device has
        /// reported any.
        var pressure: Float?
        var stage: Int = 1
    }

    private(set) var press: Press?

    public init() {}

    /// The share of `clickStrength` for a press at `pressure` (nil when the
    /// device reports none: a mouse) and force-click `stage`.
    public static func share(pressure: Float?, stage: Int) -> Float {
        guard let pressure else { return OrbLook.clickMouseShare }
        let p = min(max(pressure, 0), 1)
        let base = OrbLook.clickLightShare + (1 - OrbLook.clickLightShare) * p
        return stage >= 2 ? base * OrbLook.forceClickBoost : base
    }

    /// The button went down. `direction` is the surface point under the
    /// pointer, nil off the ball; `onTower` when it landed on a tower.
    public mutating func pressed(at direction: SIMD3<Float>?, onTower: Bool) {
        press = nil
        guard let direction, !onTower else { return }
        press = Press(direction: direction)
    }

    /// The device reported `pressure` (0...1) at force-click `stage`. Only a
    /// firmer press counts: Force Touch reports the pressure easing off on
    /// the way to release.
    public mutating func pressureChanged(_ pressure: Float, stage: Int) {
        guard var current = press else { return }
        current.pressure = max(current.pressure ?? 0, pressure)
        current.stage = max(current.stage, stage)
        press = current
    }

    /// The press moved far enough to become a drag: no rock.
    public mutating func dragged() {
        press = nil
    }

    /// The button came up: the rock falls, if the press is still a click.
    public mutating func released() -> Impulse? {
        defer { press = nil }
        guard let current = press else { return nil }
        return Impulse(direction: current.direction, share: Self.share(pressure: current.pressure, stage: current.stage))
    }
}
