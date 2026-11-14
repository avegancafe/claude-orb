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

    public static func url(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        if let override = environment[environmentKey], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        // orb-hook uses $HOME, so prefer it here too.
        let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home).appendingPathComponent(defaultRelativePath)
    }
}
