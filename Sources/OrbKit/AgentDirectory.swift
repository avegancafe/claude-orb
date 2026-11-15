import Foundation

/// Session names, from `claude agents --json`: the names Claude Code shows in
/// its agent view (set by `/rename`, or generated).
///
/// That command prints a JSON array with one object per active session:
/// `{"sessionId": …, "name": …, "pid": …, "cwd": …, "kind": …, "status": …}`.
public enum AgentDirectory {
    /// Session id → name, for every entry with both. Anything malformed is
    /// ignored rather than failing the lookup.
    public static func names(fromJSON data: Data) -> [String: String] {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [:] }
        var names: [String: String] = [:]
        for case let entry as [String: Any] in entries {
            guard
                let id = entry["sessionId"] as? String, !id.isEmpty,
                let name = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                !name.isEmpty
            else { continue }
            names[id] = name
        }
        return names
    }

    /// What the peek calls a session: its agent-view name if Claude Code knows
    /// one, else its project folder's name, else the start of its id.
    public static func displayName(sessionID: String, cwd: String?, names: [String: String]) -> String {
        if let name = names[sessionID] { return name }
        if let folder = PeekContent.folderName(cwd) { return folder }
        return String(sessionID.prefix(8))
    }
}
