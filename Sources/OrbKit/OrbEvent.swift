import Foundation

/// One Claude Code hook event, as orb-hook recorded it in the event file.
///
/// orb-hook keeps only an allowlist of fields (see plugin/bin/orb-hook), so
/// this is all there is. What each event does to the orb's surface waits on
/// "How do sessions shape the terrain?".
public struct OrbEvent: Equatable, Sendable {
    /// When orb-hook ran, in nanoseconds since 1970. Hook payloads carry no
    /// time of their own.
    public var time: UInt64
    /// orb-hook's parent: the `claude` process. Lets the app tell later whether
    /// a session that never sent `SessionEnd` is still alive.
    public var parentPID: Int32
    public var sessionID: String
    /// `hook_event_name`, e.g. `SessionStart`, `PreToolUse`, `Stop`.
    public var name: String
    /// The one field that says most about this event: the tool for tool
    /// events, `source` for SessionStart, `reason` for SessionEnd, and so on.
    public var detail: String?
    public var cwd: String?
    /// How long a tool call took (PostToolUse and PostToolUseFailure).
    public var durationMS: Int?
    /// The question text of an AskUserQuestion call, for the event log.
    public var questions: [String]
    /// Set when the event fired inside a subagent (and on SubagentStart and
    /// SubagentStop). Subagent work never changes the parent's live state.
    public var agentID: String?

    public init(
        time: UInt64, parentPID: Int32, sessionID: String, name: String,
        detail: String? = nil, cwd: String? = nil, durationMS: Int? = nil, questions: [String] = [],
        agentID: String? = nil
    ) {
        self.time = time
        self.parentPID = parentPID
        self.sessionID = sessionID
        self.name = name
        self.detail = detail
        self.cwd = cwd
        self.durationMS = durationMS
        self.questions = questions
        self.agentID = agentID
    }

    /// Parses one line of the event file. Returns nil for anything malformed,
    /// including events without a session, so one bad line never stops the rest.
    public static func parse(line: Data) -> OrbEvent? {
        guard
            let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            let event = object["event"] as? [String: Any],
            let sessionID = event["session_id"] as? String, !sessionID.isEmpty,
            let name = event["hook_event_name"] as? String, !name.isEmpty
        else { return nil }

        let time = (object["t"] as? NSNumber)?.uint64Value ?? 0
        let parentPID = (object["ppid"] as? NSNumber)?.int32Value ?? 0
        return OrbEvent(
            time: time, parentPID: parentPID, sessionID: sessionID, name: name,
            detail: detailKeys(for: name).lazy.compactMap { event[$0] as? String }.first,
            cwd: event["cwd"] as? String,
            durationMS: (event["duration_ms"] as? NSNumber)?.intValue,
            questions: (event["questions"] as? [Any])?.compactMap { $0 as? String } ?? [],
            agentID: event["agent_id"] as? String)
    }

    private static func detailKeys(for name: String) -> [String] {
        switch name {
        case "SessionStart": return ["source"]
        case "SessionEnd": return ["reason"]
        case "Notification": return ["notification_type"]
        case "StopFailure": return ["error"]
        default: return ["tool_name"]
        }
    }

    /// One log line, keyed by session: `[1a2b3c4d] PostToolUse Read 12ms`.
    public var logDescription: String {
        var parts = ["[\(sessionID.prefix(8))]", name]
        if let detail { parts.append(detail) }
        if let durationMS { parts.append("\(durationMS)ms") }
        if let question = questions.first {
            let short = question.count > 60 ? question.prefix(59) + "…" : Substring(question)
            parts.append("\"\(short)\"")
        }
        return parts.joined(separator: " ")
    }
}

/// Splits a byte stream into lines, holding back a trailing partial line until
/// its newline arrives (orb-hook may be mid-write when the app reads).
public struct LineSplitter {
    private var pending = Data()

    public init() {}

    public mutating func append(_ data: Data) -> [Data] {
        pending.append(data)
        var lines: [Data] = []
        while let newline = pending.firstIndex(of: UInt8(ascii: "\n")) {
            let line = pending[pending.startIndex..<newline]
            if !line.isEmpty { lines.append(Data(line)) }
            pending.removeSubrange(pending.startIndex...newline)
        }
        return lines
    }

    public mutating func reset() {
        pending.removeAll()
    }
}
