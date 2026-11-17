import Foundation

/// Builds sessions from events: applies them in order and keeps each session's
/// anchor, live state, questions and work.
///
/// Applying the same events twice gives the same result: events are deduped by
/// (time, name, session id), so a replayed event file changes nothing.
public struct SessionStore: Equatable, Sendable {
    // PROVISIONAL: "How do sessions shape the terrain?"
    // Every rule below (what counts as a question, what counts as work, how
    // long a silent working session lasts) is a placeholder until that
    // decision is settled.

    /// A working session with no events for this long goes done. Esc fires no
    /// Stop, so without this an interrupted session would work forever.
    public static let workingTimeout: TimeInterval = 120
    /// Work credited per UserPromptSubmit.
    public static let workPerPrompt: TimeInterval = 1
    /// Work credited per finished tool call that has no `duration_ms`.
    public static let workPerToolWithoutDuration: TimeInterval = 1
    /// A session silent this long has ended, even without a SessionEnd or a
    /// gone process (a safety net, e.g. for a session with no known process).
    public static let silenceLimit: TimeInterval = 6 * 3600
    /// How many recent work event times a session keeps, for its tower's pull.
    public static let workTimesKept = 8

    public private(set) var sessions: [String: OrbSession] = [:]
    private var seen: Set<EventKey> = []
    /// For sessions that came from the history file: the latest event time
    /// already counted in them. Replayed events at or before it are skipped,
    /// so loading history and then replaying the event file changes nothing.
    /// Only history sessions get one: live events from parallel subagent
    /// hooks can land in the file slightly out of time order.
    private var historyWatermarks: [String: UInt64] = [:]

    public init() {}

    private struct EventKey: Hashable, Sendable {
        var time: UInt64
        var name: String
        var sessionID: String
    }


    /// Applies events in order and returns the live-state changes they caused.
    @discardableResult
    public mutating func apply(_ events: [OrbEvent]) -> [LiveStateChange] {
        events.flatMap { apply($0) }
    }

    /// Ends working sessions that have been silent for `workingTimeout`.
    @discardableResult
    /// Brings live states up to `now`: a working session gone quiet goes
    /// done, and a session that has ended without saying so is ended (its
    /// `claude` process is gone, by `isRunning`, or it's been silent for
    /// `silenceLimit`). Returns the live-state changes.
    public mutating func tick(
        now: Date, isRunning: (Int32) -> Bool = { _ in true }
    ) -> [LiveStateChange] {
        var changes: [LiveStateChange] = []
        for id in sessions.keys.sorted() {
            if let change = expire(id, at: now) { changes.append(change) }
            if let change = endIfGone(id, at: now, isRunning: isRunning) { changes.append(change) }
        }
        return changes
    }

    /// Ends a session whose process has gone or that has been silent too long.
    private mutating func endIfGone(
        _ id: String, at now: Date, isRunning: (Int32) -> Bool
    ) -> LiveStateChange? {
        guard var session = sessions[id], session.endedAt == nil else { return nil }
        let silentUntil = session.lastEventAt.addingTimeInterval(Self.silenceLimit)
        let processGone = session.parentPID > 0 && !isRunning(session.parentPID)
        guard processGone || now >= silentUntil else { return nil }
        let at = processGone ? now : silentUntil
        let before = session.liveState
        session.endedAt = at
        session.liveState = .done
        session.waitingSince = nil
        session.waitingReason = nil
        sessions[id] = session
        return before == .done ? nil : LiveStateChange(sessionID: id, from: before, to: .done, at: at)
    }

    // MARK: - Rules

    /// Applies one event and returns the live-state changes it caused.
    @discardableResult
    public mutating func apply(_ event: OrbEvent) -> [LiveStateChange] {
        guard seen.insert(EventKey(time: event.time, name: event.name, sessionID: event.sessionID)).inserted
        else { return [] }
        if let watermark = historyWatermarks[event.sessionID], event.time <= watermark {
            return replayLiveState(event)
        }

        let time = event.date
        var changes: [LiveStateChange] = []

        if sessions[event.sessionID] == nil {
            // Created on the first event seen, not only on SessionStart, which
            // is missed when the plugin is enabled mid-session.
            let anchor = Anchor.pick(for: event.sessionID, avoiding: sessions.values.map(\.anchor))
            sessions[event.sessionID] = OrbSession(
                id: event.sessionID, anchor: anchor, at: time, parentPID: event.parentPID, cwd: event.cwd)
            changes.append(LiveStateChange(sessionID: event.sessionID, from: nil, to: .done, at: time))
        } else if let change = expire(event.sessionID, at: time) {
            // Replay: the silence before this event already ended the work.
            changes.append(change)
        }

        var session = sessions[event.sessionID]!
        let before = session.liveState
        session.lastEventAt = max(session.lastEventAt, time)
        session.lastEventNanos = max(session.lastEventNanos, event.time)
        if event.parentPID != 0 { session.parentPID = event.parentPID }
        if let cwd = event.cwd { session.cwd = cwd }
        let work = Self.work(of: event)
        session.workSeconds += work
        if work > 0 {
            session.workTimes.append(time)
            if session.workTimes.count > Self.workTimesKept { session.workTimes.removeFirst() }
        }

        // PROVISIONAL: "How do sessions shape the terrain?"
        // Subagent events count as work and can wake a session that went
        // still while its subagent ran a long tool, but they never start or
        // end a wait: a subagent's tool call can't answer its parent's question.
        if event.agentID == nil {
            Self.updateLiveState(&session, for: event, at: time)
        } else if event.kind == .work, session.liveState == .done, session.endedAt == nil {
            session.liveState = .working
        }

        sessions[event.sessionID] = session
        if session.liveState != before {
            changes.append(LiveStateChange(sessionID: event.sessionID, from: before, to: session.liveState, at: time))
        }
        return changes
    }

    /// An event the history already counts: its questions, work, times and
    /// folder are in the loaded session, so only its effect on live state is
    /// replayed. History doesn't save live state, so without this a session
    /// still waiting across a relaunch of the orb would lose its pin until the
    /// question was answered.
    private mutating func replayLiveState(_ event: OrbEvent) -> [LiveStateChange] {
        guard var session = sessions[event.sessionID] else { return [] }
        let before = session.liveState
        let time = event.date
        if event.agentID == nil {
            Self.updateLiveState(&session, for: event, at: time, counting: false)
        } else if event.kind == .work, session.liveState == .done, session.endedAt == nil {
            session.liveState = .working
        }
        sessions[event.sessionID] = session
        guard session.liveState != before else { return [] }
        return [LiveStateChange(sessionID: event.sessionID, from: before, to: session.liveState, at: time)]
    }

    // PROVISIONAL: "How do sessions shape the terrain?"
    /// - Parameter counting: false when replaying an event the history already
    ///   counts: the live state moves, but questions aren't counted twice.
    private static func updateLiveState(
        _ session: inout OrbSession, for event: OrbEvent, at time: Date, counting: Bool = true
    ) {
        // An inferred end (a gone process, a long silence) was a guess: a later
        // event from the session proves it alive, so it reopens. Only a resume
        // undoes an explicit SessionEnd.
        if let ended = session.endedAt, !session.endedBySessionEnd, time > ended, event.kind != .end {
            session.endedAt = nil
        }
        switch event.kind {
        case .question:
            guard session.endedAt == nil else { return }
            // One wait is one question: the Notification that follows a
            // PermissionRequest about six seconds later, or a PermissionRequest
            // for an AskUserQuestion, doesn't raise a second peak.
            guard session.liveState != .waiting else { return }
            session.liveState = .waiting
            session.waitingSince = time
            session.waitingReason = event.name == "PreToolUse"
                ? .question(event.questions.first)
                : .permission(tool: event.name == "PermissionRequest" ? event.detail : nil)
            guard counting else { return }
            session.questionCount += 1
            session.questionTimes.append(time)
            if let question = event.questions.first { session.lastQuestion = question }

        case .work:
            session.waitingSince = nil
            session.waitingReason = nil
            // After SessionEnd only a resume brings a session back.
            if session.endedAt == nil { session.liveState = .working }

        case .stop:
            session.waitingSince = nil
            session.waitingReason = nil
            session.liveState = .done

        case .end:
            session.waitingSince = nil
            session.waitingReason = nil
            session.liveState = .done
            session.endedAt = time
            session.endedBySessionEnd = true

        case .resume:
            // `--resume` keeps the session id, so it reopens the same session.
            session.endedAt = nil
            session.endedBySessionEnd = false

        case .other:
            // e.g. Notification idle_prompt about 60 s after every Stop, or a
            // SubagentStop: neither means the session started working again.
            break
        }
    }

    /// Seconds of work this event adds to its session's valley.
    // PROVISIONAL: "How do sessions shape the terrain?"
    private static func work(of event: OrbEvent) -> TimeInterval {
        switch event.name {
        case "UserPromptSubmit":
            return workPerPrompt
        case "PostToolUse", "PostToolUseFailure":
            // Answering a question isn't the session's work; its duration is
            // the user's thinking time.
            guard event.detail != "AskUserQuestion" else { return 0 }
            if let ms = event.durationMS { return TimeInterval(ms) / 1000 }
            return workPerToolWithoutDuration
        default:
            // PreToolUse is the same call as its PostToolUse; counted there.
            return 0
        }
    }

    private mutating func expire(_ id: String, at now: Date) -> LiveStateChange? {
        guard var session = sessions[id], session.liveState == .working,
              now.timeIntervalSince(session.lastEventAt) >= Self.workingTimeout
        else { return nil }
        let at = session.lastEventAt.addingTimeInterval(Self.workingTimeout)
        session.liveState = .done
        sessions[id] = session
        return LiveStateChange(sessionID: id, from: .working, to: .done, at: at)
    }
}

// MARK: - History

/// What an import changed.
public struct HistoryMergeSummary: Equatable, Sendable {
    /// Sessions that weren't here before.
    public var added = 0
    /// Sessions here that the imported copy replaced, because it was newer.
    public var replaced = 0
    /// Sessions in the import that lost to the copy here.
    public var kept = 0
    /// Records that couldn't be used (no id, or a broken anchor).
    public var skipped = 0

    public init(added: Int = 0, replaced: Int = 0, kept: Int = 0, skipped: Int = 0) {
        self.added = added
        self.replaced = replaced
        self.kept = kept
        self.skipped = skipped
    }
}

extension SessionStore {
    /// A store seeded from a loaded history. Sessions come back done, with
    /// their anchors fixed, and replaying events they already count changes
    /// nothing.
    public init(history: OrbHistory) {
        self.init()
        merge(history)
    }

    /// Everything worth keeping, for the history file or an export.
    public func history(exportedAt: Date) -> OrbHistory {
        OrbHistory(
            exportedAt: exportedAt,
            sessions: sessions.values.sorted { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }.map(SessionRecord.init))
    }

    /// Merges a history in by session id: the union of both, and for an id in
    /// both, the copy whose `lastEventAt` is later (a tie keeps the copy here).
    // PROVISIONAL: "What's in the history file?"
    @discardableResult
    public mutating func merge(_ history: OrbHistory) -> HistoryMergeSummary {
        var summary = HistoryMergeSummary()
        for record in history.sessions {
            guard let incoming = record.session else {
                summary.skipped += 1
                continue
            }
            if let existing = sessions[incoming.id] {
                guard incoming.lastEventAt > existing.lastEventAt else {
                    summary.kept += 1
                    continue
                }
                summary.replaced += 1
            } else {
                summary.added += 1
            }
            sessions[incoming.id] = incoming
            historyWatermarks[incoming.id] = incoming.lastEventNanos
        }
        return summary
    }
}

extension OrbEvent {
    /// When orb-hook recorded the event.
    var date: Date { Date(timeIntervalSince1970: TimeInterval(time) / 1_000_000_000) }

    enum Kind {
        case question, work, stop, end, resume, other
    }

    // PROVISIONAL: "How do sessions shape the terrain?"
    var kind: Kind {
        switch name {
        case "PreToolUse":
            return detail == "AskUserQuestion" ? .question : .work
        case "PermissionRequest":
            return .question
        case "Notification":
            return detail == "permission_prompt" ? .question : .other
        case "UserPromptSubmit", "PostToolUse", "PostToolUseFailure":
            return .work
        case "Stop", "StopFailure":
            return .stop
        case "SessionEnd":
            return .end
        case "SessionStart":
            return detail == "resume" ? .resume : .other
        default:
            return .other
        }
    }
}
