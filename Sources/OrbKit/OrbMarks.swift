import Foundation
import simd

/// One session's marks as the orb draws them: a peak and a valley at its
/// anchor, already eroded, plus what drives their motion.
public struct Mark: Equatable, Sendable {
    /// Unit vector on the orb where the marks sit.
    public var anchor: SIMD3<Float>
    /// Peak height after erosion, as a fraction of the core radius.
    public var peakHeight: Float
    /// Valley depth after erosion, as a fraction of the core radius.
    public var valleyDepth: Float
    /// Shown by motion only: a waiting peak twitches, a working valley ripples.
    public var liveState: LiveState
    /// Fixed per session, so no two marks move in step. 0..<2π.
    public var phase: Float

    public init(anchor: SIMD3<Float>, peakHeight: Float, valleyDepth: Float, liveState: LiveState, phase: Float) {
        self.anchor = anchor
        self.peakHeight = peakHeight
        self.valleyDepth = valleyDepth
        self.liveState = liveState
        self.phase = phase
    }
}

/// Turns sessions into marks: how tall peaks grow, how deep valleys dig, and
/// how fast both erode.
// PROVISIONAL: "How do sessions shape the terrain?"
public enum OrbMarks {
    /// Speeds erosion up for testing: `CLAUDE_ORB_EROSION_SCALE=1000` erodes a
    /// three-day half-life in about four minutes.
    public static let erosionScaleVariable = "CLAUDE_ORB_EROSION_SCALE"

    /// Peak height for a session that has asked `questionCount` questions,
    /// before erosion. Grows with every question, each adding less, and never
    /// passes `peakMaxHeight`.
    public static func peakHeight(questionCount: Int) -> Float {
        guard questionCount > 0 else { return 0 }
        return OrbLook.peakMaxHeight * (1 - exp(-Float(questionCount) / OrbLook.peakGrowthQuestions))
    }

    /// Valley depth for `workSeconds` of work, before erosion: logarithmic in
    /// the minutes worked, capped at `valleyMaxDepth`.
    public static func valleyDepth(workSeconds: Double) -> Float {
        guard workSeconds > 0 else { return 0 }
        let depth = OrbLook.valleyDepthPerLogMinute * Float(log(1 + workSeconds / 60))
        return min(depth, OrbLook.valleyMaxDepth)
    }

    /// What's left of a mark `age` seconds after its session's last event:
    /// 1 when fresh, halving every `erosionHalfLife`. `scale` speeds it up.
    public static func erosion(age: TimeInterval, scale: Double = 1) -> Float {
        let halfLives = max(age, 0) * max(scale, 0) / OrbLook.erosionHalfLife
        return Float(exp2(-halfLives))
    }

    /// The erosion speed-up from `CLAUDE_ORB_EROSION_SCALE`, or 1 when it's
    /// unset or not a positive number.
    public static func erosionScale(environment: [String: String] = ProcessInfo.processInfo.environment) -> Double {
        guard let value = environment[erosionScaleVariable].flatMap(Double.init), value > 0, value.isFinite
        else { return 1 }
        return value
    }

    /// The marks to draw at `now`: the `limit` most recently active sessions,
    /// eroded, minus any that have faded away.
    public static func marks<S: Sequence>(
        from sessions: S, now: Date, erosionScale: Double = 1, limit: Int = OrbLook.maxMarks
    ) -> [Mark] where S.Element == OrbSession {
        let recent = sessions.sorted { ($0.lastEventAt, $0.id) > ($1.lastEventAt, $1.id) }.prefix(max(limit, 0))
        return recent.compactMap { session in
            let left = erosion(age: now.timeIntervalSince(session.lastEventAt), scale: erosionScale)
            let peak = peakHeight(questionCount: session.questionCount) * left
            let valley = valleyDepth(workSeconds: session.workSeconds) * left
            let visible = max(peak / OrbLook.peakMaxHeight, valley / OrbLook.valleyMaxDepth)
            // A live session always shows, so its motion can't vanish with its marks.
            guard visible >= OrbLook.markFadeThreshold || session.liveState != .done else { return nil }
            let anchor = SIMD3<Float>(Float(session.anchor.x), Float(session.anchor.y), Float(session.anchor.z))
            let phase = Float(Double(StableHash.fnv1a64(session.id) % 1_000_000) / 1_000_000 * 2 * .pi)
            return Mark(
                anchor: simd_normalize(anchor), peakHeight: peak, valleyDepth: valley,
                liveState: session.liveState, phase: phase)
        }
    }
}

// MARK: - Per-frame motion

extension Mark {
    /// The three entries the vertex shader reads for this mark at `time`:
    /// - anchor (xyz) and peak height with any twitch (w);
    /// - peak tip direction (xyz) and valley depth (w);
    /// - valley ripple height, ripple phase, how strongly the mark clears
    ///   spikes, unused.
    func shaderData(at time: Double) -> [SIMD4<Float>] {
        var height = peakHeight
        var tip = anchor

        if liveState == .waiting {
            // Quick, irregular jitter that comes and goes in bursts.
            let s = time * Double(OrbLook.peakTwitchSpeed) + Double(phase)
            let jitter = Float((sin(s) + 0.7 * sin(s * 2.31 + 1.3) + 0.5 * sin(s * 3.77 + 2.1)) / 2.2)
            let sideways = Float((sin(s * 1.63 + 0.4) + 0.6 * sin(s * 2.89 + 2.7)) / 1.6)
            let burstAngle = time * Double(OrbLook.peakTwitchBurstRate) + Double(phase) * 2
            let burst = Float(max(0, sin(burstAngle)))
            let gate = 0.25 + 0.75 * burst * burst
            height *= 1 + OrbLook.peakTwitchHeight * jitter * gate
            let helper: SIMD3<Float> = abs(anchor.y) < 0.99 ? [0, 1, 0] : [1, 0, 0]
            let a = simd_normalize(simd_cross(anchor, helper))
            let b = simd_cross(anchor, a)
            tip = simd_normalize(anchor + (a * jitter + b * sideways) * OrbLook.peakTwitchLean * gate)
        }

        var ripple: Float = 0
        var ripplePhase: Float = 0
        if liveState == .working {
            ripple = OrbLook.valleyRippleAmplitude
            ripplePhase = OrbRenderer.wavePhase(
                time: time, speed: OrbLook.valleyRippleSpeed, length: OrbLook.valleyRippleLength) + phase
        }

        let presence = min(1, max(peakHeight / OrbLook.peakMaxHeight, valleyDepth / OrbLook.valleyMaxDepth))
        return [
            SIMD4<Float>(anchor, max(height, 0)),
            SIMD4<Float>(tip, valleyDepth),
            SIMD4<Float>(ripple, ripplePhase, OrbLook.markSpikeClearing * presence, 0),
        ]
    }
}
