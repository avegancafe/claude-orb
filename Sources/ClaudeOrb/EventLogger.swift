import Foundation
import OrbKit
import os

/// Follows the event file, logs every event by session and feeds them to a
/// `SessionStore`, logging each live-state change once replay is done. Nothing
/// reaches the orb's surface yet.
///
/// Logs go to the unified log (subsystem `dev.avegancafe.ClaudeOrb`, category
/// `events`) and to stderr, so `swift run ClaudeOrb` shows them directly.
final class EventLogger {
    private let tail: EventTail
    private let logger = Logger(subsystem: "dev.avegancafe.ClaudeOrb", category: "events")
    /// Events seen so far, per session.
    private(set) var countsBySession: [String: Int] = [:]
    /// Sessions built from the events: anchors, live states, questions, work.
    private(set) var store = SessionStore()
    private var replayedCount = 0
    private var caughtUp = false
    /// Ends working sessions that went silent (Esc fires no Stop).
    private var tickTimer: Timer?
    private static let tickInterval: TimeInterval = 10

    init(url: URL = EventFile.url()) {
        tail = EventTail(url: url)
        tail.onEvents = { [weak self] events in self?.log(events) }
        tail.onCaughtUp = { [weak self] in
            guard let self else { return }
            self.caughtUp = true
            self.emit(
                "Replayed \(self.replayedCount) events from \(self.countsBySession.count) sessions; following new ones")
            // Sessions replayed from long ago shouldn't still be working.
            self.store.tick(now: Date())
            self.logSessions()
            self.startTicking()
        }
    }

    func start() {
        emit("Following the event file at \(tail.url.path)")
        tail.start()
    }

    private func log(_ events: [OrbEvent]) {
        for event in events {
            countsBySession[event.sessionID, default: 0] += 1
            if !caughtUp { replayedCount += 1 }
            emit(event.logDescription)
            let changes = store.apply(event)
            if caughtUp { changes.forEach { emit($0.logDescription) } }
        }
        if tail.skippedLines > 0 {
            emit("Skipped \(tail.skippedLines) malformed lines so far")
        }
    }

    private func startTicking() {
        guard tickTimer == nil else { return }
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.store.tick(now: Date()).forEach { self.emit($0.logDescription) }
        }
    }

    private func logSessions() {
        let sessions = store.sessions.values.sorted { $0.startedAt < $1.startedAt }
        for session in sessions {
            emit(
                "[\(session.id.prefix(8))] \(session.liveState.rawValue), \(session.questionCount) questions, "
                    + "\(Int(session.workSeconds))s of work, \(session.cwd ?? "no folder")")
        }
    }

    private func emit(_ message: String) {
        logger.info("\(message, privacy: .public)")
        FileHandle.standardError.write(Data("ClaudeOrb: \(message)\n".utf8))
    }
}
