import Foundation

/// What the peek shows for a waiting session: who it is, where it's working,
/// what it's asking and how long it has waited. Pure data, so the AppKit
/// popover stays a thin view of it.
public struct PeekContent: Equatable, Sendable {
    public var sessionID: String
    /// The session's name (see `AgentDirectory.displayName`).
    public var title: String
    /// The project folder's name, e.g. `claude-orb`.
    public var folderName: String?
    /// The full project path, shown dimmed under the name.
    public var folderPath: String?
    /// The exact question, or what the session wants permission for.
    public var question: String
    /// `waiting 3m`.
    public var waitingText: String

    public init(session: OrbSession, title: String, now: Date) {
        sessionID = session.id
        self.title = title
        folderName = Self.folderName(session.cwd)
        folderPath = session.cwd
        question = Self.question(for: session)
        waitingText = Self.waitingText(since: session.waitingSince ?? session.lastEventAt, now: now)
    }

    /// `waiting <1m`, `waiting 3m`, `waiting 1h 5m`, `waiting 2d 3h`.
    public static func waitingText(since: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(since) / 60))
        switch minutes {
        case 0: return "waiting <1m"
        case ..<60: return "waiting \(minutes)m"
        case ..<(24 * 60):
            let (h, m) = minutes.quotientAndRemainder(dividingBy: 60)
            return m == 0 ? "waiting \(h)h" : "waiting \(h)h \(m)m"
        default:
            let (d, h) = (minutes / 60).quotientAndRemainder(dividingBy: 24)
            return h == 0 ? "waiting \(d)d" : "waiting \(d)d \(h)h"
        }
    }

    /// The last path component of a project folder, or nil without one.
    public static func folderName(_ cwd: String?) -> String? {
        guard let cwd, !cwd.isEmpty else { return nil }
        let trimmed = cwd.hasSuffix("/") && cwd.count > 1 ? String(cwd.dropLast()) : cwd
        let name = (trimmed as NSString).lastPathComponent
        return name.isEmpty ? nil : name
    }

    static func question(for session: OrbSession) -> String {
        switch session.waitingReason {
        case .question(let text?) where !text.isEmpty:
            return text
        case .permission(let tool?) where !tool.isEmpty:
            return "Wants permission to use \(tool)"
        case .permission:
            return "Wants your permission"
        case .question, .none:
            return "Waiting for you"
        }
    }
}

/// When an open peek has to go away.
public enum PeekLifecycle {
    /// True once the session it shows has stopped waiting (or is gone): the
    /// question was answered, the session moved on, or it ended.
    public static func shouldClose(showing sessionID: String, in store: SessionStore) -> Bool {
        store.sessions[sessionID]?.liveState != .waiting
    }

    /// The session the debug menu's "peek" opens: the one that started waiting
    /// most recently.
    public static func latestWaiting(in store: SessionStore) -> OrbSession? {
        store.sessions.values
            .filter { $0.liveState == .waiting }
            .max { ($0.waitingSince ?? $0.lastEventAt, $0.id) < ($1.waitingSince ?? $1.lastEventAt, $1.id) }
    }
}
