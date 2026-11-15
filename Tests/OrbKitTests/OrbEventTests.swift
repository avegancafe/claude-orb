import Foundation
import Testing
@testable import OrbKit

struct OrbEventTests {
    static func line(_ event: String, t: UInt64 = 1_794_699_511_425_101_000, ppid: Int = 4242) -> Data {
        Data(#"{"t":\#(t),"ppid":\#(ppid),"event":\#(event)}"#.utf8)
    }

    @Test func parsesAToolEvent() throws {
        let event = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"1a2b3c4d-5e6f","hook_event_name":"PreToolUse","tool_name":"Read","cwd":"/tmp/x","tool_input":{"file_path":"/a"}}"#)))
        #expect(event == OrbEvent(
            time: 1_794_699_511_425_101_000, parentPID: 4242, sessionID: "1a2b3c4d-5e6f",
            name: "PreToolUse", detail: "Read", cwd: "/tmp/x"))
        #expect(event.logDescription == "[1a2b3c4d] PreToolUse Read")
    }

    @Test func picksTheTellingDetailPerEvent() throws {
        let start = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"s","hook_event_name":"SessionStart","source":"resume"}"#)))
        #expect(start.detail == "resume")
        let end = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"s","hook_event_name":"SessionEnd","reason":"clear"}"#)))
        #expect(end.detail == "clear")
        let note = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"s","hook_event_name":"Notification","notification_type":"idle_prompt"}"#)))
        #expect(note.detail == "idle_prompt")
        let stop = try #require(OrbEvent.parse(line: Self.line(#"{"session_id":"s","hook_event_name":"Stop"}"#)))
        #expect(stop.detail == nil)
        #expect(stop.logDescription == "[s] Stop")
    }

    @Test func readsDurationAndQuestions() throws {
        let post = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"abcdefghij","hook_event_name":"PostToolUse","tool_name":"Bash","duration_ms":12}"#)))
        #expect(post.durationMS == 12)
        #expect(post.logDescription == "[abcdefgh] PostToolUse Bash 12ms")

        let ask = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"s","hook_event_name":"PreToolUse","tool_name":"AskUserQuestion","questions":["Ship it?","Now?"]}"#)))
        #expect(ask.questions == ["Ship it?", "Now?"])
        #expect(ask.logDescription == #"[s] PreToolUse AskUserQuestion "Ship it?""#)
    }

    @Test func readsTheSubagent() throws {
        let inside = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash","agent_id":"a1","agent_type":"Explore"}"#)))
        #expect(inside.agentID == "a1")
        let main = try #require(OrbEvent.parse(line: Self.line(
            #"{"session_id":"s","hook_event_name":"PostToolUse","tool_name":"Bash"}"#)))
        #expect(main.agentID == nil)
    }

    @Test func rotatedFileName() {
        #expect(EventFile.rotatedURL(for: URL(fileURLWithPath: "/a/events.jsonl")).path == "/a/events.1.jsonl")
        #expect(EventFile.rotatedURL(for: URL(fileURLWithPath: "/a/log")).path == "/a/log.1.jsonl")
    }

    @Test(arguments: [
        "not json",
        #"{"t":1,"ppid":2,"event":null}"#,
        #"{"t":1,"ppid":2,"event":{"hook_event_name":"Stop"}}"#,
        #"{"t":1,"ppid":2,"event":{"session_id":"s"}}"#,
        #"{"t":1,"ppid":2,"event":{"session_id":"","hook_event_name":"Stop"}}"#,
    ])
    func rejectsMalformedLines(_ text: String) {
        #expect(OrbEvent.parse(line: Data(text.utf8)) == nil)
    }

    @Test func splitterHoldsPartialLines() {
        var splitter = LineSplitter()
        #expect(splitter.append(Data("one\ntw".utf8)) == [Data("one".utf8)])
        #expect(splitter.append(Data("o\n\nthree".utf8)) == [Data("two".utf8)])
        #expect(splitter.append(Data("\n".utf8)) == [Data("three".utf8)])
    }

    @Test func eventFilePath() {
        #expect(EventFile.url(environment: ["HOME": "/Users/x"]).path
            == "/Users/x/Library/Application Support/ClaudeOrb/events.jsonl")
        #expect(EventFile.url(environment: ["HOME": "/Users/x", EventFile.environmentKey: "/tmp/e.jsonl"]).path
            == "/tmp/e.jsonl")
    }
}
