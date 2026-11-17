/// How often a stepped theme (Cel) poses, from moment to moment, the way
/// hand-drawn animation mixes them: on ones for fast action, where twos would
/// strobe (a fling, a click's impact, a tower snapping back or yanked); on
/// twos for ordinary motion; and on threes once everything has been calm a
/// while, for the idle drift.
///
/// The switch has hysteresis, so it doesn't flicker between cadences: fast
/// action has to drop below a lower bar than the one it rose above, and ones
/// hold for a moment once begun. It only picks a rate; `OrbClock` steps on it
/// and never jumps the spin when it changes.
public struct OrbCadence: Equatable, Sendable {
    public enum Mode: Equatable, Sendable {
        case ones, twos, threes
    }

    public struct Style: Equatable, Sendable {
        /// Poses per second on ones, twos and threes.
        public var onesRate: Double = OrbLook.celOnesRate
        public var twosRate: Double = OrbLook.animationStepRate
        public var threesRate: Double = OrbLook.celThreesRate
        /// The user's turn (radians per second): over `fastSpin` goes to
        /// ones, and stays there until it drops under `fastSpinExit`.
        public var fastSpin: Float = OrbLook.celFastSpin
        public var fastSpinExit: Float = OrbLook.celFastSpinExit
        /// The fastest tower (core radii per second), the same way.
        public var fastTower: Float = OrbLook.celFastTower
        public var fastTowerExit: Float = OrbLook.celFastTowerExit
        /// How long an impact (a click's rock, a tower's wiggle) keeps ones.
        public var burst: Double = OrbLook.celBurst
        /// Ones hold at least this long once begun.
        public var minOnes: Double = OrbLook.celMinOnes
        /// Below these, nothing counts as moving (bar the automatic spin).
        public var calmSpin: Float = OrbLook.celCalmSpin
        public var calmTower: Float = OrbLook.celCalmTower
        /// Seconds of calm before twos ease to threes.
        public var idleAfter: Double = OrbLook.celIdleAfter

        public init() {}
    }

    public var style: Style
    public private(set) var mode: Mode = .twos
    private var onesSince: Double = -.infinity
    private var burstUntil: Double = -.infinity
    private var lastActive: Double = -.infinity

    public init(style: Style = Style()) {
        self.style = style
    }

    /// Poses per second for the current mode.
    public var rate: Double {
        switch mode {
        case .ones: return style.onesRate
        case .twos: return style.twosRate
        case .threes: return style.threesRate
        }
    }

    /// An impact (a click's rock, a tower's wiggle) at `now`: ones for a
    /// moment, whatever else is moving.
    public mutating func impact(at now: Double) {
        burstUntil = max(burstUntil, now + style.burst)
        lastActive = now
    }

    /// Picks the cadence at `now` (seconds, any monotonic clock) from how
    /// fast the user is turning the orb and its fastest tower is moving, and
    /// whether a drag is under way. Returns the poses per second to step at.
    @discardableResult
    public mutating func update(now: Double, spinSpeed: Float, towerSpeed: Float, dragging: Bool = false) -> Double {
        let ones = mode == .ones
        let fast = now < burstUntil
            || spinSpeed > (ones ? style.fastSpinExit : style.fastSpin)
            || towerSpeed > (ones ? style.fastTowerExit : style.fastTower)
        if dragging || fast || spinSpeed > style.calmSpin || towerSpeed > style.calmTower {
            lastActive = now
        }
        if fast {
            if !ones { onesSince = now }
            mode = .ones
        } else if ones && now - onesSince < style.minOnes {
            // Hold ones a moment, so a burst doesn't flicker.
        } else if now - lastActive >= style.idleAfter {
            mode = .threes
        } else {
            mode = .twos
        }
        return rate
    }
}
