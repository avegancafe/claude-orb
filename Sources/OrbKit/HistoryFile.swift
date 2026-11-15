import Foundation

/// The history file on disk: `~/Library/Application Support/ClaudeOrb/history.json`.
///
/// It's what lets marks outlive the event file, which orb-hook rotates. The
/// app loads it at launch, replays the event file on top, and saves it a
/// couple of seconds after changes and on quit.
public struct HistoryFile: Sendable {
    /// Overrides the history file's path (for tests and trying things out).
    public static let environmentKey = "CLAUDE_ORB_HISTORY_FILE"
    // PROVISIONAL: "What's in the history file?"
    public static let defaultRelativePath = "Library/Application Support/ClaudeOrb/history.json"

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    public static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[environmentKey], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(defaultRelativePath)
    }

    public enum LoadOutcome: Equatable {
        /// No history yet: a first launch.
        case missing
        case loaded(OrbHistory)
        /// The file couldn't be read. It was moved aside to `movedTo` (nil if
        /// even that failed), and the app starts fresh.
        case corrupt(movedTo: URL?)
        /// Written by a newer version of the app. Left untouched; the caller
        /// must not save over it.
        case newerVersion(Int)
    }

    /// Loads the history. Never throws: an unreadable file is moved aside to
    /// `history.corrupt-<timestamp>.json` so it can be inspected, and the app
    /// starts fresh rather than failing to launch.
    public func load(now: Date = Date()) -> LoadOutcome {
        guard let data = FileManager.default.contents(atPath: url.path) else {
            return FileManager.default.fileExists(atPath: url.path) ? moveAside(now: now) : .missing
        }
        do {
            return .loaded(try OrbHistory.decode(data))
        } catch HistoryError.newerVersion(let version) {
            return .newerVersion(version)
        } catch {
            return moveAside(now: now)
        }
    }

    /// Saves atomically (a temporary file renamed over the old one), so a
    /// crash mid-write never leaves half a history. Private to the user.
    public func save(_ history: OrbHistory) throws {
        try Self.write(history, to: url)
    }

    /// Writes `history` to any file atomically: the history file itself, or an
    /// export.
    public static func write(_ history: OrbHistory, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        try history.encoded().write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Where an unreadable history file is moved: next to it, stamped with
    /// the time (UTC, to the millisecond).
    public func corruptURL(at date: Date) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "yyyyMMdd'T'HHmmss.SSS'Z'"
        let stem = url.deletingPathExtension().lastPathComponent
        return url.deletingLastPathComponent()
            .appendingPathComponent("\(stem).corrupt-\(formatter.string(from: date)).json")
    }

    private func moveAside(now: Date) -> LoadOutcome {
        let destination = corruptURL(at: now)
        do {
            try FileManager.default.moveItem(at: url, to: destination)
            return .corrupt(movedTo: destination)
        } catch {
            return .corrupt(movedTo: nil)
        }
    }
}
