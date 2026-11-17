import Foundation
import simd

/// One session's marks as the orb draws them: its magnet (from the session's
/// start until it ends) and the valley its pulling has left, already eroded.
///
/// A mark only says what the magnet wants: how hard it pulls and when it
/// was yanked. The tower's actual height, a spring chasing that pull, lives
/// in `OrbFluid`, which steps it through time.
public struct Mark: Equatable, Sendable {
    /// Unit vector on the orb where the marks sit.
    public var anchor: SIMD3<Float>
    /// The magnet's base pull: how tall the tower stands at rest, as a
    /// fraction of the core radius. Grows with the work done.
    public var pull: Float
    /// The valley's mound height after erosion, as a fraction of the core
    /// radius: the plastic set the pulling has left (see `OrbMarks.valley`).
    public var valley: Float
    public var liveState: LiveState
    /// Whether the session has ended: closed, its process gone, or silent
    /// too long. Not the same as done, which only means its turn is over.
    public var ended: Bool
    /// Fixed per session, so no two towers move in step. 0..<2π.
    public var phase: Float
    /// When the session asked its latest questions, in seconds since the
    /// reference date (`Date.timeIntervalSinceReferenceDate`). Each yanked
    /// the tower.
    public var questionTimes: [Double]
    /// When its latest work events came in, on the same clock. Each pulled a
    /// little harder for a moment.
    public var workTimes: [Double]
    /// When the current wait started, on the same clock; nil unless waiting.
    public var waitingSince: Double?
    /// The session the marks belong to, so the fluid and a click on its tower can find it.
    public var sessionID: String

    public init(
        anchor: SIMD3<Float>, pull: Float, valley: Float, liveState: LiveState, ended: Bool = false, phase: Float,
        questionTimes: [Double] = [], workTimes: [Double] = [], waitingSince: Double? = nil, sessionID: String = ""
    ) {
        self.ended = ended
        self.anchor = anchor
        self.pull = pull
        self.valley = valley
        self.liveState = liveState
        self.phase = phase
        self.questionTimes = questionTimes
        self.workTimes = workTimes
        self.waitingSince = waitingSince
        self.sessionID = sessionID
    }

    /// Whether a magnet is pulling up a tower: while the session is ongoing,
    /// from its start until it ends, through every turn and the pauses
    /// between them. When it ends the magnet vanishes and the tower snaps back.
    public var hasMagnet: Bool { !ended }

    /// How hard the magnet pulls at `time` (seconds since the reference date):
    /// its base pull, fluttering (strong while working, gentle between turns
    /// and while waiting, when the tower rattles sideways instead: `rattle`),
    /// plus the eased-off extra from recent work.
    /// 0 without a magnet.
    public func target(at time: Double) -> Float {
        guard hasMagnet else { return 0 }
        let flutter = switch liveState {
        case .working:
            Flutter(interval: OrbLook.flutterInterval, amount: OrbLook.flutterAmount, seed: seed)
        case .done, .waiting:
            Flutter(interval: OrbLook.flutterInterval, amount: OrbLook.idleFlutterAmount, seed: seed)
        }
        var bump: Float = 0
        for work in workTimes where work <= time {
            bump += OrbLook.workPullBump * Float(exp(-(time - work) / OrbLook.workPullEase))
        }
        return pull * (1 + flutter.value(at: time)) + bump
    }

    /// A seed fixed per session, for its flutter.
    var seed: UInt64 { UInt64(phase * 1_000_000) }

    /// How far a waiting tower's tip is rattled sideways at `time` (on the
    /// marks' clock): a tangent offset in the rest frame, mostly along one
    /// side-to-side line fixed per session, quick and irregular like a shaken
    /// antenna. The base stays planted. It eases in over
    /// `waitingRattleOnset` as the wait starts and is zero otherwise.
    public func rattle(at time: Double) -> SIMD3<Float> {
        guard liveState == .waiting, !ended else { return .zero }
        let since = waitingSince.map { time - $0 } ?? OrbLook.waitingRattleOnset
        let x = Float(min(max(since / OrbLook.waitingRattleOnset, 0), 1))
        let onset = x * x * (3 - 2 * x)
        guard onset > 0 else { return .zero }
        let helper: SIMD3<Float> = abs(anchor.y) < 0.99 ? [0, 1, 0] : [1, 0, 0]
        let a = simd_normalize(simd_cross(anchor, helper))
        let b = simd_cross(anchor, a)
        let across = a * cos(phase + 1.3) + b * sin(phase + 1.3)
        let along = simd_cross(anchor, across)
        let t = time.truncatingRemainder(dividingBy: 3600) * OrbLook.waitingRattleRate
        let swing = Self.rattleNoise(t, seed &+ 11) * 1.0
        let wobble = Self.rattleNoise(t * 0.8 + 31, seed &+ 23) * 0.35
        return (across * swing + along * wobble) * (OrbLook.waitingRattle * onset)
    }

    /// Smooth value noise in -1...1, one octave plus a quicker half, from
    /// seeded lattice values: irregular, never a clean sine.
    static func rattleNoise(_ t: Double, _ seed: UInt64) -> Float {
        func lattice(_ i: Int64) -> Float {
            var rng = SplitMix64(seed: seed &* 0x9E37_79B9_7F4A_7C15 ^ UInt64(bitPattern: i))
            return rng.nextSigned()
        }
        func octave(_ x: Double) -> Float {
            let i = Int64(x.rounded(.down))
            let f = Float(x - Double(i))
            let u = f * f * (3 - 2 * f)
            return lattice(i) + (lattice(i + 1) - lattice(i)) * u
        }
        return (octave(t) + 0.5 * octave(t * 2.3 + 17)) / 1.5
    }
}

/// A magnet's flutter: at random moments, about one per `interval`-long slot
/// (anywhere in it, so the gaps vary from almost nothing to two slots), the
/// pull jumps to its base times 1 + a random amount within ±`amount`, and
/// holds there until the next change. Symmetric, so over time it averages
/// out to the base pull. Any moment can be asked for: nothing is remembered.
public struct Flutter: Equatable, Sendable {
    public var interval: Double
    public var amount: Float
    public var seed: UInt64

    public init(interval: Double, amount: Float, seed: UInt64) {
        self.interval = interval
        self.amount = amount
        self.seed = seed
    }

    /// The change of slot `slot`: when it happens, and the level it sets.
    func change(_ slot: Int) -> (time: Double, level: Float) {
        var rng = SplitMix64(seed: seed ^ (UInt64(bitPattern: Int64(slot)) &* 0x9E37_79B9_7F4A_7C15))
        let time = (Double(slot) + 0.5 + 0.5 * Double(rng.nextSigned())) * interval
        return (time, amount * rng.nextSigned())
    }

    /// The flutter at `time`, within ±`amount`.
    public func value(at time: Double) -> Float {
        guard interval > 0 else { return 0 }
        let slot = Int((time / interval).rounded(.down))
        let now = change(slot)
        return time >= now.time ? now.level : change(slot - 1).level
    }
}

/// Turns sessions into marks: how hard magnets pull, how much valley the
/// pulling leaves, and how fast valleys erode.
// PROVISIONAL: "How do sessions shape the terrain?"
public enum OrbMarks {
    /// Speeds erosion up for testing: `CLAUDE_ORB_EROSION_SCALE=1000` erodes a
    /// three-day half-life in about four minutes.
    public static let erosionScaleVariable = "CLAUDE_ORB_EROSION_SCALE"

    /// A magnet's base pull after `workSeconds` of work: `towerMinHeight` at
    /// first, rising with every minute, each adding less, towards `towerMaxHeight`.
    public static func pull(workSeconds: Double) -> Float {
        let minutes = Float(max(workSeconds, 0) / 60)
        let grown = 1 - exp(-minutes / OrbLook.towerGrowthMinutes)
        return OrbLook.towerMinHeight + (OrbLook.towerMaxHeight - OrbLook.towerMinHeight) * grown
    }

    /// The valley a magnet leaves behind, before erosion: a plastic set that
    /// grows with how hard and how long it pulled (pull × work minutes) and
    /// saturates at `valleyMaxHeight`. 0 for a session that never worked.
    public static func valley(workSeconds: Double) -> Float {
        guard workSeconds > 0 else { return 0 }
        let strain = pull(workSeconds: workSeconds) * Float(workSeconds / 60)
        return OrbLook.valleyMaxHeight * (1 - exp(-strain / OrbLook.valleySaturation))
    }

    /// What's left of a valley `age` seconds after its session's last event:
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
    /// minus ended ones whose valleys have eroded away.
    public static func marks<S: Sequence>(
        from sessions: S, now: Date, erosionScale: Double = 1, limit: Int = OrbLook.maxMarks
    ) -> [Mark] where S.Element == OrbSession {
        let recent = sessions.sorted { ($0.lastEventAt, $0.id) > ($1.lastEventAt, $1.id) }.prefix(max(limit, 0))
        return recent.compactMap { session in
            let left = erosion(age: now.timeIntervalSince(session.lastEventAt), scale: erosionScale)
            let valley = valley(workSeconds: session.workSeconds) * left
            // An ongoing session always shows, so its tower can't vanish with its valley.
            let ended = session.endedAt != nil
            guard valley / OrbLook.valleyMaxHeight >= OrbLook.markFadeThreshold || !ended else { return nil }
            let anchor = SIMD3<Float>(Float(session.anchor.x), Float(session.anchor.y), Float(session.anchor.z))
            let phase = Float(Double(StableHash.fnv1a64(session.id) % 1_000_000) / 1_000_000 * 2 * .pi)
            let waiting = session.liveState == .waiting ? session.waitingSince : nil
            return Mark(
                anchor: simd_normalize(anchor), pull: pull(workSeconds: session.workSeconds), valley: valley,
                liveState: session.liveState, ended: ended, phase: phase,
                // Older questions and work have long since rung down.
                questionTimes: session.questionTimes.suffix(4).map(\.timeIntervalSinceReferenceDate),
                workTimes: session.workTimes.map(\.timeIntervalSinceReferenceDate),
                waitingSince: waiting?.timeIntervalSinceReferenceDate,
                sessionID: session.id)
        }
    }
}
