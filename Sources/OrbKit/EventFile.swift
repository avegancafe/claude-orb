import Foundation

/// Where orb-hook writes and the app reads: the event file.
///
/// Keep in step with `plugin/bin/orb-hook`, which resolves the same path the
/// same way (an override variable, else a fixed spot under the home folder).
public enum EventFile {
    /// Overrides the event file's path, for both orb-hook and the app.
    public static let environmentKey = "CLAUDE_ORB_EVENT_FILE"

    /// The default path, relative to the home folder.
    public static let defaultRelativePath = "Library/Application Support/ClaudeOrb/events.jsonl"

    /// orb-hook rotates the event file once it reaches this size (overridable
    /// with `CLAUDE_ORB_EVENT_FILE_MAX_BYTES`): it's renamed to
    /// `rotatedURL(for:)`, replacing the previous one, and a fresh file starts.
    /// The app doesn't enforce it; it's here so the scheme is written down once.
    public static let maxBytes = 5 * 1024 * 1024

    /// The one older file kept after a rotation: `events.jsonl` → `events.1.jsonl`.
    public static func rotatedURL(for url: URL) -> URL {
        let name = url.lastPathComponent
        let rotated = name.hasSuffix(".jsonl")
            ? String(name.dropLast(".jsonl".count)) + ".1.jsonl"
            : name + ".1.jsonl"
        return url.deletingLastPathComponent().appendingPathComponent(rotated)
    }

    public static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[environmentKey], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        // orb-hook uses $HOME, so prefer it here too.
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(defaultRelativePath)
    }
}
