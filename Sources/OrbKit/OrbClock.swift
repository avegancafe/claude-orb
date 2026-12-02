/// The orb's animation clock. A theme with a `stepRate` (Cel) animates in
/// held steps: "on twos" at 12 poses a second, each pose held for two frames
/// at 24 fps, so the motion snaps like hand-drawn animation. A theme without
/// one (Ferrofluid) moves continuously.
///
/// It drives all three of the renderer's clocks together, on the same tick:
/// - `time`: seconds since the animation started;
/// - `wallTime`: the clock the fluid runs on (towers, waves, raindrops,
///   clicks), as session events are;
/// - `spinTime`: the rotation, which holds while the user drags the orb.
///
/// When stepped, `time` and `wallTime` are exactly the same throughout a
/// step, so the renderer draws the same pose (and a frame that would repeat
/// it can be skipped). `spinTime` is never held, though: a stepped theme's
/// orb turns smoothly while its fluid — the boops, the towers' bounces —
/// stays on the step, which is what makes those read as animation rather
/// than as a slower orb. Switching between stepped and continuous never
/// jumps the spin.
public struct OrbClock {
    /// Poses per second, or nil to move continuously. Can change at any time.
    public var stepRate: Double?
    /// Index of the current step, `floor(elapsed × rate)`, while stepped.
    public private(set) var step: Int64?
    /// Seconds since the animation started, held to the start of the step.
    public private(set) var time: Double = 0
    /// Seconds since the reference date, sampled once when the pose began.
    public private(set) var wallTime: Double = 0
    /// The spin's clock: runs with `elapsed`, scaled by `spinRate`, and never
    /// held to the step.
    public private(set) var spinTime: Double = 0
    private var lastElapsed: Double?

    public init(stepRate: Double? = nil) {
        self.stepRate = stepRate
    }

    /// Moves the clock to `elapsed` seconds since the animation started.
    /// Returns true when a new pose began: every tick when continuous, only
    /// at a new step when stepped. `wall` is only read when a pose begins.
    /// `spinRate` scales how fast the spin's clock runs (0...1: held while
    /// the user drags the orb, easing back in after), so it never jumps.
    @discardableResult
    public mutating func tick(elapsed: Double, wall: () -> Double, spinRate: Double = 1) -> Bool {
        // The spin runs on `elapsed` itself, whether or not the pose steps:
        // on twos the fluid holds still between poses, the orb does not.
        if let lastElapsed { spinTime += max(elapsed - lastElapsed, 0) * min(max(spinRate, 0), 1) }
        lastElapsed = elapsed
        let poseTime: Double
        if let stepRate, stepRate > 0 {
            let index = Int64((elapsed * stepRate).rounded(.down))
            guard index != step else { return false }
            step = index
            // A lower rate (ones to twos) can land on a step that began
            // before the pose on screen: hold time there rather than go back.
            poseTime = max(Double(index) / stepRate, time)
        } else {
            step = nil
            poseTime = elapsed
        }
        time = poseTime
        wallTime = wall()
        return true
    }
}
