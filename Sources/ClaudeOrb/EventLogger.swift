import Foundation
import OrbKit
import os

/// Follows the event file, logs every event by session and feeds them to a
/// `SessionStore`, logging each live-state change once replay is done. The orb
/// reads the store for its marks (see `AppDelegate`).
///
/// Also keeps the history file: loads it at launch and seeds the store with it
/// (anchors stay where they were), replays the event file on top (events the
/// history already counts change nothing), then saves it a couple of seconds
/// after changes and on quit. That's what keeps marks once orb-hook rotates
/// their events out of the event file.
///
/// Logs go to the unified log (subsystem `dev.avegancafe.ClaudeOrb`, category
/// `events`) and to stderr, so `swift run ClaudeOrb` shows them directly.
final class EventLogger {
    private let tail: EventTail
    private let historyFile: HistoryFile
    private let logger = Logger(subsystem: "dev.avegancafe.ClaudeOrb", category: "events")
    /// Events seen so far, per session.
    private(set) var countsBySession: [String: Int] = [:]
    /// Sessions built from the history and the events: anchors, live states,
    /// questions, work.
    private(set) var store = SessionStore()
    /// Called on the main queue whenever the sessions change (new events, a
    /// session going still, an import). The peek uses it to close once its
    /// session stops waiting.
    var onSessionsChanged: ((SessionStore) -> Void)?
    private var replayedCount = 0
    private var caughtUp = false
    /// True once the event file has been replayed and sessions that ended
    /// while the app was away have been found: the store is ready to draw.
    private(set) var isReady = false
    /// Ends working sessions that went silent (Esc fires no Stop).
    private var tickTimer: Timer?
    private static let tickInterval: TimeInterval = 10

    // MARK: History saving

    /// False when the history file on disk mustn't be overwritten: it's from a
    /// newer version of the app, or it was unreadable and couldn't be moved aside.
    private var canSaveHistory = true
    private var historyDirty = false
    private var pendingSave: DispatchWorkItem?
    /// How long to wait after a change before saving, so a burst of events
    /// costs one write.
    private static let saveDelay: TimeInterval = 2

    init(url: URL = EventFile.url(), historyFile: HistoryFile = HistoryFile(url: HistoryFile.url())) {
        tail = EventTail(url: url)
        self.historyFile = historyFile
        tail.onEvents = { [weak self] events in self?.log(events) }
        tail.onCaughtUp = { [weak self] in
            guard let self else { return }
            self.caughtUp = true
            self.emit(
                "Replayed \(self.replayedCount) events from \(self.countsBySession.count) sessions; following new ones")
            // Sessions replayed from long ago shouldn't still be working, and
            // ones whose process has gone have ended (they come back as
            // valleys, with no snap-back replayed).
            self.changed(!self.store.tick(now: Date(), isRunning: ProcessTree.isRunning).isEmpty)
            self.isReady = true
            self.logSessions()
            self.startTicking()
        }
    }

    func start() {
        loadHistory()
        emit("Following the event file at \(tail.url.path)")
        tail.start()
    }

    // MARK: Events

    private func log(_ events: [OrbEvent]) {
        let before = store.sessions
        for event in events {
            countsBySession[event.sessionID, default: 0] += 1
            if !caughtUp { replayedCount += 1 }
            emit(event.logDescription)
            let changes = store.apply(event)
            if caughtUp { changes.forEach { emit($0.logDescription) } }
        }
        changed(store.sessions != before)
        if tail.skippedLines > 0 {
            emit("Skipped \(tail.skippedLines) malformed lines so far")
        }
    }

    private func startTicking() {
        guard tickTimer == nil else { return }
        tickTimer = Timer.scheduledTimer(withTimeInterval: Self.tickInterval, repeats: true) { [weak self] _ in
            guard let self else { return }
            let changes = self.store.tick(now: Date(), isRunning: ProcessTree.isRunning)
            changes.forEach { self.emit($0.logDescription) }
            self.changed(!changes.isEmpty)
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

    // MARK: History

    private func loadHistory() {
        switch historyFile.load() {
        case .missing:
            emit("No history yet; it will be saved to \(historyFile.url.path)")
        case .loaded(let history):
            store = SessionStore(history: history)
            emit("Loaded \(store.sessions.count) sessions from \(historyFile.url.path)")
        case .corrupt(let movedTo):
            if let movedTo {
                emit("The history file couldn't be read; moved it to \(movedTo.path) and started fresh")
            } else {
                // Couldn't move it either: don't save over what might be recoverable.
                canSaveHistory = false
                emit("The history file couldn't be read or moved aside; not saving history this run")
            }
        case .newerVersion(let version):
            canSaveHistory = false
            emit("The history file is from a newer Claude Orb (format \(version)); not loading or saving it")
        }
    }

    /// Notes a change to the sessions and saves a couple of seconds later.
    private func changed(_ didChange: Bool) {
        guard didChange else { return }
        onSessionsChanged?(store)
        guard canSaveHistory else { return }
        historyDirty = true
        pendingSave?.cancel()
        let save = DispatchWorkItem { [weak self] in self?.saveHistoryNow() }
        pendingSave = save
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: save)
    }

    /// Saves now if anything changed since the last save. Called on quit.
    func saveHistoryNow() {
        pendingSave?.cancel()
        pendingSave = nil
        guard canSaveHistory, historyDirty else { return }
        do {
            try historyFile.save(store.history(exportedAt: Date()))
            historyDirty = false
        } catch {
            emit("Couldn't save the history file: \(error.localizedDescription)")
        }
    }

    /// Writes a copy of the history to `url`.
    func exportHistory(to url: URL) throws {
        try HistoryFile.write(store.history(exportedAt: Date()), to: url)
        emit("Exported \(store.sessions.count) sessions to \(url.path)")
    }

    /// Merges a history file in by session id (see `SessionStore.merge`).
    /// Throws `HistoryError.newerVersion` for a file from a newer app.
    func importHistory(from url: URL) throws -> HistoryMergeSummary {
        let history = try OrbHistory.decode(try Data(contentsOf: url))
        let summary = store.merge(history)
        emit(
            "Imported \(url.lastPathComponent): \(summary.added) new, \(summary.replaced) updated, "
                + "\(summary.kept) already newer here, \(summary.skipped) skipped")
        changed(summary.added + summary.replaced > 0)
        return summary
    }

    private func emit(_ message: String) {
        logger.info("\(message, privacy: .public)")
        FileHandle.standardError.write(Data("ClaudeOrb: \(message)\n".utf8))
    }
}
