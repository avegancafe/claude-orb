import Foundation
import OrbKit

/// Looks up session names with `claude agents --json`, off the main thread,
/// with a timeout, and caches the answer briefly so opening the peek again
/// doesn't run `claude` again.
final class AgentNames {
    /// How long a lookup's answer is reused.
    static let cacheLifetime: TimeInterval = 30
    /// A lookup that takes longer than this is abandoned.
    static let timeout: TimeInterval = 5

    private let queue = DispatchQueue(label: "dev.avegancafe.ClaudeOrb.agent-names")
    private var cached: (names: [String: String], at: Date)?

    /// Calls `completion` on the main queue with the session id → name map,
    /// or an empty one if `claude` isn't installed or doesn't answer in time.
    func lookup(_ completion: @escaping ([String: String]) -> Void) {
        queue.async {
            if let cached = self.cached, Date().timeIntervalSince(cached.at) < Self.cacheLifetime {
                let names = cached.names
                DispatchQueue.main.async { completion(names) }
                return
            }
            let names = Self.run().map(AgentDirectory.names(fromJSON:)) ?? [:]
            self.cached = (names, Date())
            DispatchQueue.main.async { completion(names) }
        }
    }

    /// Runs `claude agents --json` and returns its stdout, or nil.
    private static func run() -> Data? {
        guard let claude = findClaude() else { return nil }
        let process = Process()
        process.executableURL = claude
        process.arguments = ["agents", "--json"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        do { try process.run() } catch { return nil }

        // Read on another thread so a chatty process can't fill the pipe and
        // stall, while this one enforces the timeout.
        var data = Data()
        let reader = DispatchGroup()
        reader.enter()
        DispatchQueue.global().async {
            data = output.fileHandleForReading.readDataToEndOfFile()
            reader.leave()
        }
        if reader.wait(timeout: .now() + timeout) == .timedOut {
            process.terminate()
            return nil
        }
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    /// `claude` on PATH, or in the usual install spots. An app opened from
    /// Finder gets a minimal PATH that rarely includes them.
    static func findClaude(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        let home = environment["HOME"] ?? NSHomeDirectory()
        let path = (environment["PATH"] ?? "").split(separator: ":").map(String.init)
        let candidates = path + ["\(home)/.local/bin", "\(home)/.claude/local", "/opt/homebrew/bin", "/usr/local/bin"]
        for directory in candidates {
            let url = URL(fileURLWithPath: directory).appendingPathComponent("claude")
            if FileManager.default.isExecutableFile(atPath: url.path) { return url }
        }
        return nil
    }
}
