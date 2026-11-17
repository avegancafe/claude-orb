import Foundation

/// What a session is doing right now. The orb shows it by motion, never color.
public enum LiveState: String, Equatable, Sendable {
    /// The session needs the user: its tower stretches up tall and rattles.
    case waiting
    /// The session is working: rings ripple out from its tower's foot.
    case working
    /// The session has finished its turn: its tower stands quietly. Whether
    /// it has also ended (and its tower snapped back) is `endedAt`.
    case done
}

/// One Claude Code session as the orb knows it, built up from its events.
public struct OrbSession: Equatable, Sendable {
    public let id: String
    /// The project folder, from the latest event that carried one.
    public var cwd: String?
    /// When the first event for this session was seen.
    public var startedAt: Date
    /// When the latest event for this session (or one of its subagents) was seen.
    public var lastEventAt: Date
    /// The same moment as orb-hook recorded it, in nanoseconds since 1970.
    /// Kept apart from `lastEventAt` because a `Date` can't hold nanoseconds
    /// at today's timestamps. After a load from history, events at or before
    /// it are already counted (see `SessionStore.seed(from:)`).
    public var lastEventNanos: UInt64 = 0
    /// When the session ended: SessionEnd, its process gone, or a long
    /// silence (see `SessionStore.tick`). Cleared if the session is resumed,
    /// or, unless it ended with a SessionEnd, by any later event.
    public var endedAt: Date?
    /// True when it ended with an explicit SessionEnd, which only a resume
    /// undoes. An end inferred from a gone process or a long silence is undone
    /// by the session's next event: it's evidently still alive.
    public var endedBySessionEnd = false
    public var liveState: LiveState
    /// The point on the orb's surface (a unit vector) where this session's
    /// marks are made. Fixed once assigned.
    public let anchor: SIMD3<Double>
    /// How many questions the session has asked: each yanks its tower.
    public var questionCount: Int
    /// When each question was asked.
    public var questionTimes: [Date]
    /// How much work the session has done, in seconds: how hard its magnet pulls.
    public var workSeconds: Double
    /// When its latest work events came in (the last few only). Each pulls
    /// its tower a little harder for a moment. Not kept in the history: it
    /// only matters while the session is live.
    public var workTimes: [Date] = []
    /// When the current wait started; nil unless waiting.
    public var waitingSince: Date?
    /// The `claude` process that sent the latest event.
    public var parentPID: Int32

    public init(id: String, anchor: SIMD3<Double>, at time: Date, parentPID: Int32, cwd: String?) {
        self.id = id
        self.cwd = cwd
        self.startedAt = time
        self.lastEventAt = time
        self.endedAt = nil
        // PROVISIONAL: "How do sessions shape the terrain?"
        // A session that has started but not yet worked is still, like done.
        self.liveState = .done
        self.anchor = anchor
        self.questionCount = 0
        self.questionTimes = []
        self.workSeconds = 0
        self.waitingSince = nil
        self.parentPID = parentPID
    }
}

/// A session's live state changed.
public struct LiveStateChange: Equatable, Sendable {
    public var sessionID: String
    public var from: LiveState?
    public var to: LiveState
    public var at: Date

    /// One log line: `[1a2b3c4d] working → waiting`.
    public var logDescription: String {
        "[\(sessionID.prefix(8))] \(from.map(\.rawValue) ?? "new") → \(to.rawValue)"
    }
}
