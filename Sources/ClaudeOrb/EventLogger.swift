import Foundation
import OrbKit
import os

/// Follows the event file and logs every event by session. Nothing reaches the
/// orb's surface yet: how events become marks waits on "How do sessions shape
/// the terrain?".
///
/// Logs go to the unified log (subsystem `dev.avegancafe.ClaudeOrb`, category
/// `events`) and to stderr, so `swift run ClaudeOrb` shows them directly.
final class EventLogger {
    private let tail: EventTail
    private let logger = Logger(subsystem: "dev.avegancafe.ClaudeOrb", category: "events")
    /// Events seen so far, per session.
    private(set) var countsBySession: [String: Int] = [:]
    private var replayedCount = 0
    private var caughtUp = false

    init(url: URL = EventFile.url()) {
        tail = EventTail(url: url)
        tail.onEvents = { [weak self] events in self?.log(events) }
        tail.onCaughtUp = { [weak self] in
            guard let self else { return }
            self.caughtUp = true
            self.emit(
                "Replayed \(self.replayedCount) events from \(self.countsBySession.count) sessions; following new ones")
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
        }
        if tail.skippedLines > 0 {
            emit("Skipped \(tail.skippedLines) malformed lines so far")
        }
    }

    private func emit(_ message: String) {
        logger.info("\(message, privacy: .public)")
        FileHandle.standardError.write(Data("ClaudeOrb: \(message)\n".utf8))
    }
}
