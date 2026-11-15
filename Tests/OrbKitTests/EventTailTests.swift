import Foundation
import Testing
@testable import OrbKit

struct EventTailTests {
    /// Collects what a tail delivers, safe to read from the test.
    final class Collector: @unchecked Sendable {
        private let lock = NSLock()
        private var _events: [OrbEvent] = []
        private var _caughtUp = false
        var events: [OrbEvent] { lock.withLock { _events } }
        var caughtUp: Bool { lock.withLock { _caughtUp } }
        func add(_ new: [OrbEvent]) { lock.withLock { _events += new } }
        func markCaughtUp() { lock.withLock { _caughtUp = true } }
    }

    static func line(session: String, name: String = "PreToolUse") -> String {
        #"{"t":1,"ppid":2,"event":{"session_id":"\#(session)","hook_event_name":"\#(name)"}}"# + "\n"
    }

    static func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    /// Waits up to two seconds for a condition the tail's queue will make true.
    static func eventually(_ condition: () -> Bool) async throws -> Bool {
        for _ in 0..<200 {
            if condition() { return true }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        return condition()
    }

    static func makeTail(_ url: URL) -> (EventTail, Collector) {
        let collector = Collector()
        let tail = EventTail(url: url, queue: DispatchQueue(label: "test.tail"), retryInterval: .milliseconds(20))
        tail.onEvents = { collector.add($0) }
        tail.onCaughtUp = { collector.markCaughtUp() }
        return (tail, collector)
    }

    static func tempFile() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("orb-tail-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("events.jsonl")
    }

    @Test func replaysThenFollowsLiveAppends() async throws {
        let url = try Self.tempFile()
        // Two good lines, one malformed, and a half-written line at the end.
        let partial = Self.line(session: "c")
        let split = partial.index(partial.startIndex, offsetBy: 20)
        try (Self.line(session: "a", name: "SessionStart") + "garbage\n" + Self.line(session: "b")
            + partial[..<split]).write(to: url, atomically: true, encoding: .utf8)

        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.caughtUp })
        #expect(collector.events.map(\.sessionID) == ["a", "b"])
        #expect(tail.skippedLines == 1)

        // orb-hook finishes the half-written line, then another session writes.
        try Self.append(String(partial[split...]) + Self.line(session: "d", name: "Stop"), to: url)
        #expect(try await Self.eventually { collector.events.count == 4 })
        #expect(collector.events.map(\.sessionID) == ["a", "b", "c", "d"])
        tail.stop()
    }

    @Test func startsOverWhenTruncated() async throws {
        let url = try Self.tempFile()
        try (Self.line(session: "old1") + Self.line(session: "old2")).write(to: url, atomically: false, encoding: .utf8)
        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.events.count == 2 })

        // Truncate in place (same file), then write one shorter line.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.close()
        try Self.append(Self.line(session: "new"), to: url)
        #expect(try await Self.eventually { collector.events.count == 3 })
        #expect(collector.events.last?.sessionID == "new")
        tail.stop()
    }

    @Test func waitsForTheFileToAppear() async throws {
        let url = try Self.tempFile()
        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.caughtUp })
        #expect(collector.events.isEmpty)

        try Self.line(session: "late").write(to: url, atomically: false, encoding: .utf8)
        #expect(try await Self.eventually { collector.events.count == 1 })
        tail.stop()
    }

    /// Writes events through the real orb-hook with a tiny size cap, so it rotates.
    static func hookWrite(_ ids: [String], to url: URL, maxBytes: Int) throws {
        let env = [EventFile.environmentKey: url.path, "CLAUDE_ORB_EVENT_FILE_MAX_BYTES": "\(maxBytes)"]
        for id in ids {
            _ = try OrbHookTests.run(
                stdin: Data(#"{"session_id":"\#(id)","hook_event_name":"Stop"}"#.utf8), environment: env)
        }
    }

    @Test func survivesRotationWhileFollowing() async throws {
        let url = try Self.tempFile()
        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.caughtUp })

        // About four events per file, so this rotates several times.
        let ids = (0..<20).map { "r\($0)" }
        for id in ids {
            try Self.hookWrite([id], to: url, maxBytes: 400)
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        #expect(try await Self.eventually { collector.events.count >= ids.count })
        #expect(collector.events.map(\.sessionID) == ids, "every event once, in order, across rotations")
        #expect(FileManager.default.fileExists(atPath: EventFile.rotatedURL(for: url).path))
        tail.stop()
    }

    @Test func replayOnLaunchIncludesTheRotatedFile() async throws {
        let url = try Self.tempFile()
        let ids = (0..<6).map { "p\($0)" }
        try Self.hookWrite(ids, to: url, maxBytes: 400)  // rotates once
        let rotatedCount = try String(contentsOf: EventFile.rotatedURL(for: url), encoding: .utf8)
            .split(separator: "\n").count
        #expect(rotatedCount > 0 && rotatedCount < ids.count)

        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.caughtUp })
        #expect(collector.events.map(\.sessionID) == ids, "old file first, then the current one")
        tail.stop()
    }

    @Test func replaysTheRotatedFileWhenTheCurrentOneIsMissing() async throws {
        let url = try Self.tempFile()
        try Self.line(session: "only-old").write(to: EventFile.rotatedURL(for: url), atomically: false, encoding: .utf8)
        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.caughtUp })
        #expect(collector.events.map(\.sessionID) == ["only-old"])
        tail.stop()
    }

    @Test func followsAReplacedFile() async throws {
        let url = try Self.tempFile()
        try Self.line(session: "first").write(to: url, atomically: false, encoding: .utf8)
        let (tail, collector) = Self.makeTail(url)
        tail.start()
        #expect(try await Self.eventually { collector.events.count == 1 })

        // Rotation: the old file is removed and a new one takes its place.
        try FileManager.default.removeItem(at: url)
        try Self.line(session: "second").write(to: url, atomically: false, encoding: .utf8)
        #expect(try await Self.eventually { collector.events.count == 2 })
        #expect(collector.events.last?.sessionID == "second")
        tail.stop()
    }
}
