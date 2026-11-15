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

/// The click ripple: a press on the bare surface drops a raindrop of your
/// own there, sized by how hard you press.
///
/// It fires a moment after the button goes down (`clickCommitDelay`), soon
/// enough to feel immediate, late enough that a press turning into a drag
/// (which moves the window) can call it off; or at once on release, if
/// that comes first. A press on a pin opens the peek instead, and never
/// ripples. If the pressure climbs after it fired, the extra goes in too.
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
        var startTime: Double
        /// The latest pressure and stage, once the device has reported any.
        var pressure: Float?
        var stage: Int = 1
        /// How much has gone into the fluid so far; nil until it fires.
        var delivered: Float?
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

    /// The button went down at `time` (seconds, any steady clock). `direction`
    /// is the surface point under the pointer, nil off the ball; `onPin`
    /// when it landed on a pin.
    public mutating func pressed(at direction: SIMD3<Float>?, onPin: Bool, time: Double) {
        press = nil
        guard let direction, !onPin else { return }
        press = Press(direction: direction, startTime: time)
    }

    /// The device reported `pressure` (0...1) at force-click `stage`. Returns
    /// the extra to give the fluid if the ripple has already fired and the
    /// press got harder.
    public mutating func pressureChanged(_ pressure: Float, stage: Int) -> Impulse? {
        guard var current = press else { return nil }
        // Force Touch reports the pressure easing off on the way to release;
        // only a firmer press counts.
        current.pressure = max(current.pressure ?? 0, pressure)
        current.stage = max(current.stage, stage)
        press = current
        return topUp()
    }

    /// The press moved far enough to become a drag: no ripple, if it hasn't
    /// fired yet.
    public mutating func dragged() {
        if press?.delivered == nil { press = nil }
    }

    /// Called every frame: fires once the press has been held for `clickCommitDelay`.
    public mutating func tick(time: Double) -> Impulse? {
        guard let current = press, current.delivered == nil,
              time - current.startTime >= OrbLook.clickCommitDelay
        else { return nil }
        return fire()
    }

    /// The button came up: fires if it hasn't yet, and ends the press.
    public mutating func released() -> Impulse? {
        defer { press = nil }
        guard press?.delivered == nil, press != nil else { return nil }
        return fire()
    }

    private mutating func fire() -> Impulse? {
        guard var current = press else { return nil }
        let share = Self.share(pressure: current.pressure, stage: current.stage)
        current.delivered = share
        press = current
        return Impulse(direction: current.direction, share: share)
    }

    /// After firing, the difference if the press is now harder than what went in.
    private mutating func topUp() -> Impulse? {
        guard var current = press, let delivered = current.delivered else { return nil }
        let share = Self.share(pressure: current.pressure, stage: current.stage)
        guard share > delivered + 0.01 else { return nil }
        current.delivered = share
        press = current
        return Impulse(direction: current.direction, share: share - delivered)
    }
}
