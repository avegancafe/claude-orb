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

    // MARK: Allowlist

    /// Runs one event through the hook and returns the raw line it wrote.
    static func recorded(_ event: String) throws -> String {
        let file = try tempDir().appendingPathComponent("events.jsonl")
        let run = try run(stdin: Data(event.utf8), environment: [EventFile.environmentKey: file.path])
        #expect(run.status == 0 && run.stdout.isEmpty && run.stderr.isEmpty)
        let lines = try lines(file)
        #expect(lines.count == 1)
        return String(decoding: lines.first ?? Data(), as: UTF8.self)
    }

    static func eventObject(_ line: String) throws -> [String: Any] {
        let object = try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
        return try #require(object?["event"] as? [String: Any])
    }

    @Test func promptNeverReachesTheFile() throws {
        let line = try Self.recorded(#"""
            {"session_id":"s","hook_event_name":"UserPromptSubmit","cwd":"/w","prompt":"PROMPT-SECRET-123",
             "session_title":"TITLE-SECRET","transcript_path":"/Users/x/.claude/projects/p/s.jsonl"}
            """#)
        #expect(!line.contains("PROMPT-SECRET-123"))
        #expect(!line.contains("TITLE-SECRET"))
        #expect(!line.contains("transcript_path"))
        #expect(Set(try Self.eventObject(line).keys) == ["session_id", "hook_event_name", "cwd"])
    }

    @Test func toolResponseNeverReachesTheFile() throws {
        let line = try Self.recorded(#"""
            {"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Read","tool_use_id":"t1",
             "tool_input":{"file_path":"/secret/INPUT-PATH"},
             "tool_response":{"file":{"content":"RESPONSE-SECRET-456"}},"duration_ms":42}
            """#)
        #expect(!line.contains("RESPONSE-SECRET-456"))
        #expect(!line.contains("INPUT-PATH"))
        let event = try Self.eventObject(line)
        #expect(Set(event.keys) == ["session_id", "hook_event_name", "tool_name", "duration_ms"])
        #expect(event["duration_ms"] as? Int == 42)
    }

    @Test func otherToolInputNeverReachesTheFile() throws {
        let line = try Self.recorded(#"""
            {"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash",
             "tool_input":{"command":"echo BASH-SECRET-789","questions":[{"question":"NOT-A-REAL-QUESTION"}]}}
            """#)
        #expect(!line.contains("BASH-SECRET-789"))
        #expect(!line.contains("NOT-A-REAL-QUESTION"), "only AskUserQuestion keeps question text")
        #expect(Set(try Self.eventObject(line).keys) == ["session_id", "hook_event_name", "tool_name"])
    }

    @Test func askUserQuestionTextReachesTheFile() throws {
        let line = try Self.recorded(#"""
            {"session_id":"s","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion",
             "tool_input":{"questions":[
               {"question":"Which branch should I rebase onto?","header":"Branch",
                "options":[{"label":"main","description":"OPTION-DETAIL"}],"multiSelect":false},
               {"question":"Run the tests first?","options":[]}]}}
            """#)
        let event = try Self.eventObject(line)
        #expect(event["questions"] as? [String] == ["Which branch should I rebase onto?", "Run the tests first?"])
        #expect(!line.contains("OPTION-DETAIL"))
        let parsed = try #require(OrbEvent.parse(line: Data(line.utf8)))
        #expect(parsed.questions.count == 2)
    }

    @Test func keepsEachEventsTellingField() throws {
        let start = try Self.eventObject(Self.recorded(
            #"{"session_id":"s","hook_event_name":"SessionStart","source":"resume","model":"m","context_tokens":5}"#))
        #expect(start["source"] as? String == "resume" && start["model"] == nil && start["context_tokens"] == nil)
        let end = try Self.eventObject(Self.recorded(
            #"{"session_id":"s","hook_event_name":"SessionEnd","reason":"clear"}"#))
        #expect(end["reason"] as? String == "clear")
        let note = try Self.eventObject(Self.recorded(
            #"{"session_id":"s","hook_event_name":"Notification","notification_type":"idle_prompt","message":"MSG-SECRET"}"#))
        #expect(note["notification_type"] as? String == "idle_prompt" && note["message"] == nil)
        let failure = try Self.eventObject(Self.recorded(
            #"{"session_id":"s","hook_event_name":"StopFailure","error":"rate_limit","error_details":"DETAILS"}"#))
        #expect(failure["error"] as? String == "rate_limit" && failure["error_details"] == nil)
        let stop = try Self.eventObject(Self.recorded(
            #"{"session_id":"s","hook_event_name":"Stop","last_assistant_message":"REPLY-SECRET","background_tasks":[]}"#))
        #expect(Set(stop.keys) == ["session_id", "hook_event_name"])
    }

    @Test func subagentIdentitySurvives() throws {
        let inside = try Self.eventObject(Self.recorded(#"""
            {"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Bash",
             "agent_id":"agent-7f3","agent_type":"Explore","tool_input":{"command":"ls"}}
            """#))
        #expect(inside["agent_id"] as? String == "agent-7f3")
        #expect(inside["agent_type"] as? String == "Explore")
        #expect(inside["tool_input"] == nil)

        let stop = try Self.eventObject(Self.recorded(#"""
            {"session_id":"s","hook_event_name":"SubagentStop","agent_id":"agent-7f3","agent_type":"Explore",
             "agent_transcript_path":"/x.jsonl","last_assistant_message":"REPLY-SECRET"}
            """#))
        #expect(Set(stop.keys) == ["session_id", "hook_event_name", "agent_id", "agent_type"])

        // Main-session events carry neither.
        let main = try Self.eventObject(Self.recorded(#"{"session_id":"s","hook_event_name":"Stop"}"#))
        #expect(main["agent_id"] == nil && main["agent_type"] == nil)
    }

    @Test func unknownFutureFieldsStayOut() throws {
        let line = try Self.recorded(
            #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"Edit","brand_new_field":"FUTURE-SECRET"}"#)
        #expect(!line.contains("FUTURE-SECRET"))
    }

    // MARK: Rotation

    @Test func rotatesPastTheSizeCapKeepingOneOldFile() throws {
        let file = try Self.tempDir().appendingPathComponent("events.jsonl")
        let rotated = EventFile.rotatedURL(for: file)
        let env = [EventFile.environmentKey: file.path, "CLAUDE_ORB_EVENT_FILE_MAX_BYTES": "1000"]
        var written: [String] = []
        for i in 0..<40 {
            let id = "s\(i)"
            written.append(id)
            _ = try Self.run(stdin: Data(#"{"session_id":"\#(id)","hook_event_name":"Stop"}"#.utf8), environment: env)
        }
        let current = try Self.lines(file).compactMap { OrbEvent.parse(line: $0)?.sessionID }
        let old = try Self.lines(rotated).compactMap { OrbEvent.parse(line: $0)?.sessionID }
        // Only two files ever exist, the current one stays near the cap, and
        // what's kept is the newest events, in order, with nothing duplicated.
        let files = try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path)
        #expect(Set(files) == ["events.jsonl", "events.1.jsonl", "events.jsonl.lock"])
        #expect(try Data(contentsOf: file).count < 1000 + 200)
        #expect(old + current == Array(written.suffix(old.count + current.count)))
        #expect(!old.isEmpty && !current.isEmpty)
    }

    @Test func concurrentWritersRotateCleanly() async throws {
        let file = try Self.tempDir().appendingPathComponent("events.jsonl")
        // About 90 bytes a line, so 30 lines rotate two or three times.
        let env = [EventFile.environmentKey: file.path, "CLAUDE_ORB_EVENT_FILE_MAX_BYTES": "1000"]
        try await withThrowingTaskGroup(of: Void.self) { group in
            for i in 0..<30 {
                group.addTask {
                    _ = try Self.run(
                        stdin: Data(#"{"session_id":"c\#(i)","hook_event_name":"Stop"}"#.utf8), environment: env)
                }
            }
            try await group.waitForAll()
        }
        let all = try Self.lines(file) + Self.lines(EventFile.rotatedURL(for: file))
        #expect(all.allSatisfy { OrbEvent.parse(line: $0) != nil }, "no torn lines")
        #expect(Set(all.compactMap { OrbEvent.parse(line: $0)?.sessionID }).count == all.count, "no duplicates")
        #expect(try Data(contentsOf: file).count < 1000 + 200)
        #expect(all.count < 30, "it rotated, dropping the oldest file")
    }
}
