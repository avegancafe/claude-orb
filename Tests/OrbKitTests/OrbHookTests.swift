import Foundation
import Testing
@testable import OrbKit

/// Runs the real plugin/bin/orb-hook as Claude Code would: event JSON on stdin.
struct OrbHookTests {
    static let hook = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("plugin/bin/orb-hook")

    struct Run { var status: Int32; var stdout: Data; var stderr: Data }

    static func run(stdin: Data, environment: [String: String]) throws -> Run {
        let process = Process()
        process.executableURL = hook
        process.environment = environment
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        input.fileHandleForWriting.write(stdin)
        try input.fileHandleForWriting.close()
        let out = output.fileHandleForReading.readDataToEndOfFile()
        let err = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return Run(status: process.terminationStatus, stdout: out, stderr: err)
    }

    static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("orb-hook-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func lines(_ url: URL) throws -> [Data] {
        var splitter = LineSplitter()
        return splitter.append(try Data(contentsOf: url))
    }

    @Test func appendsOneParsableLineSilently() throws {
        let dir = try Self.tempDir()
        let file = dir.appendingPathComponent("nested/events.jsonl")
        // Pretty-printed on purpose: the hook must fold it onto one line.
        let event = """
            {
              "session_id": "sess-1",
              "hook_event_name": "PreToolUse",
              "tool_name": "Read"
            }
            """
        let run = try Self.run(stdin: Data(event.utf8), environment: [EventFile.environmentKey: file.path])
        #expect(run.status == 0)
        #expect(run.stdout.isEmpty && run.stderr.isEmpty)

        let lines = try Self.lines(file)
        #expect(lines.count == 1)
        let parsed = try #require(OrbEvent.parse(line: lines[0]))
        #expect(parsed.sessionID == "sess-1" && parsed.name == "PreToolUse" && parsed.detail == "Read")
        #expect(parsed.parentPID == getpid())
        let now = UInt64(Date().timeIntervalSince1970 * 1e9)
        #expect(parsed.time > now - 60_000_000_000 && parsed.time <= now)

        // Private to the user: it holds prompts and tool output.
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        #expect((attributes[.posixPermissions] as? Int) == 0o600)
        let dirAttributes = try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)
        #expect((dirAttributes[.posixPermissions] as? Int) == 0o700)
    }

    @Test func defaultPathMatchesTheApp() throws {
        let home = try Self.tempDir()
        let run = try Self.run(
            stdin: Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8),
            environment: ["HOME": home.path])
        #expect(run.status == 0)
        let expected = EventFile.url(environment: ["HOME": home.path])
        #expect(try Self.lines(expected).count == 1)
    }

    @Test func neverFailsOrSpeaks() throws {
        let unwritable = try Self.run(
            stdin: Data(#"{"session_id":"s","hook_event_name":"Stop"}"#.utf8),
            environment: [EventFile.environmentKey: "/dev/null/nope/events.jsonl"])
        #expect(unwritable.status == 0)
        #expect(unwritable.stdout.isEmpty && unwritable.stderr.isEmpty)

        let noHome = try Self.run(stdin: Data(), environment: [:])
        #expect(noHome.status == 0)
        #expect(noHome.stdout.isEmpty && noHome.stderr.isEmpty)
    }

    @Test func junkInputStillWritesAValidLine() throws {
        let file = try Self.tempDir().appendingPathComponent("events.jsonl")
        _ = try Self.run(stdin: Data("not json at all".utf8), environment: [EventFile.environmentKey: file.path])
        let lines = try Self.lines(file)
        #expect(lines.count == 1)
        let object = try JSONSerialization.jsonObject(with: lines[0]) as? [String: Any]
        #expect(object?["event"] is NSNull)
        #expect(OrbEvent.parse(line: lines[0]) == nil)  // skipped by the app
    }

    @Test func concurrentLargeEventsNeverInterleave() async throws {
        let file = try Self.tempDir().appendingPathComponent("events.jsonl")
        // Big payloads, like a Read's tool_response, from many sessions at once.
        let count = 24
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<count {
                group.addTask {
                    let filler = String(repeating: "x", count: 200_000 + i)
                    let event = #"{"session_id":"s\#(i)","hook_event_name":"PostToolUse","tool_name":"Read","tool_response":"\#(filler)"}"#
                    let run = try Self.run(stdin: Data(event.utf8), environment: [EventFile.environmentKey: file.path])
                    #expect(run.status == 0)
                }
            }
            try await group.waitForAll()
        }
        let lines = try Self.lines(file)
        #expect(lines.count == count)
        let sessions = Set(lines.compactMap { OrbEvent.parse(line: $0)?.sessionID })
        #expect(sessions.count == count, "every line should parse whole")
    }
}
