import Foundation
import simd
import Testing
@testable import OrbKit

struct HistoryTests {
    /// A morning of two sessions: questions, work, an ending.
    static let morning: [OrbEvent] = [
        event("SessionStart", "startup", at: 0, session: "alpha", ppid: 501, cwd: "/code/orb"),
        event("UserPromptSubmit", at: 1, session: "alpha"),
        event("PostToolUse", "Bash", at: 5, session: "alpha", durationMS: 2500),
        event("PreToolUse", "AskUserQuestion", at: 6, session: "alpha", questions: ["Ship it?"]),
        event("PostToolUse", "AskUserQuestion", at: 30, session: "alpha", durationMS: 24000),
        event("Stop", at: 40, session: "alpha"),
        event("SessionStart", "startup", at: 50, session: "beta", ppid: 777, cwd: "/code/api"),
        event("PostToolUse", "Read", at: 52, session: "beta", durationMS: 400),
        event("PermissionRequest", "Bash", at: 53, session: "beta"),
        event("SessionEnd", "other", at: 60, session: "alpha"),
    ]

    /// Later the same day: alpha resumes, beta gets its answer, gamma starts.
    static let afternoon: [OrbEvent] = [
        event("SessionStart", "resume", at: 3600, session: "alpha"),
        event("UserPromptSubmit", at: 3601, session: "alpha"),
        event("PostToolUse", "Edit", at: 3605, session: "alpha", durationMS: 1000),
        event("PostToolUse", "Bash", at: 3606, session: "beta", durationMS: 3000),
        event("SessionStart", "startup", at: 3610, session: "gamma", cwd: "/code/web"),
        event("PreToolUse", "AskUserQuestion", at: 3611, session: "gamma", questions: ["Which port?"]),
    ]

    static func store(_ events: [OrbEvent]) -> SessionStore {
        var store = SessionStore()
        store.apply(events)
        return store
    }

    /// Through bytes and back, as the app does across a relaunch.
    static func reloaded(_ store: SessionStore) throws -> SessionStore {
        let data = try store.history(exportedAt: Date()).encoded()
        return SessionStore(history: try OrbHistory.decode(data))
    }

    static func records(_ store: SessionStore) -> [SessionRecord] {
        store.history(exportedAt: Date(timeIntervalSince1970: 0)).sessions
    }

    static func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("orb-history-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: Format

    @Test func roundTripsExactly() throws {
        let history = Self.store(Self.morning).history(exportedAt: Date(timeIntervalSince1970: 1_794_700_000.123456))
        let decoded = try OrbHistory.decode(try history.encoded())
        #expect(decoded == history)
        #expect(decoded.sessions.map(\.id) == ["alpha", "beta"])

        let alpha = try #require(decoded.sessions.first)
        // The latest event's folder and process win (the fixture's later events use the defaults).
        #expect(alpha.cwd == "/tmp/project" && alpha.parentPID == 100)
        #expect(alpha.questionCount == 1)
        #expect(alpha.questionTimes == [SessionStoreTests.date(6)])
        #expect(alpha.workSeconds == 1 + 2.5)  // the prompt and the Bash call; answering isn't work
        #expect(alpha.endedAt == SessionStoreTests.date(60))
        #expect(alpha.lastEventNanos == SessionStoreTests.start + 60_000_000_000)
    }

    @Test func fileHasTheAgreedShape() throws {
        let data = try Self.store(Self.morning).history(exportedAt: Date()).encoded()
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(Set(object.keys) == ["version", "exportedAt", "sessions"])
        #expect(object["version"] as? Int == 1)
        let first = try #require((object["sessions"] as? [[String: Any]])?.first)
        #expect(Set(first.keys).isSuperset(of: [
            "id", "anchor", "cwd", "startedAt", "lastEventAt", "endedAt", "questionCount", "questionTimes",
            "workSeconds", "parentPID",
        ]))
        #expect(first["liveState"] == nil && first["waitingSince"] == nil, "live state isn't persisted")
        #expect(first["lastQuestion"] == nil, "no question text is kept")
    }

    @Test func loadedSessionsComeBackDoneWithTheirAnchors() throws {
        let before = Self.store(Self.morning)
        #expect(before.sessions["beta"]?.liveState == .waiting)

        let after = try Self.reloaded(before)
        for id in ["alpha", "beta"] {
            let session = try #require(after.sessions[id])
            #expect(session.liveState == .done && session.waitingSince == nil)
            #expect(session.anchor == before.sessions[id]?.anchor)
        }
    }

    // MARK: Load, then replay

    @Test func replayingAfterALoadCountsNothingTwice() throws {
        let original = Self.store(Self.morning)
        var reloaded = try Self.reloaded(original)
        reloaded.apply(Self.morning)
        #expect(Self.records(reloaded) == Self.records(original))
        // Replaying again changes nothing at all.
        #expect(reloaded.apply(Self.morning).isEmpty)
    }

    @Test func aSessionStillWaitingAcrossARelaunchKeepsWaiting() throws {
        // Beta asked for permission and nobody has answered yet when the orb
        // quits. History doesn't save live state, but the event file still
        // has the request: replaying it brings the wait back.
        let original = Self.store(Self.morning)
        var reloaded = try Self.reloaded(original)
        #expect(reloaded.sessions["beta"]?.liveState == .done, "nothing replayed yet")

        let changes = reloaded.apply(Self.morning)
        let beta = try #require(reloaded.sessions["beta"])
        #expect(beta.liveState == .waiting)
        #expect(beta.waitingSince == original.sessions["beta"]?.waitingSince)
        #expect(beta.questionCount == 1, "restored, not counted again")
        #expect(changes.last == LiveStateChange(
            sessionID: "beta", from: .working, to: .waiting, at: SessionStoreTests.date(53)))
        for id in ["alpha", "beta"] {
            #expect(reloaded.sessions[id]?.liveState == original.sessions[id]?.liveState)
        }
    }

    @Test func newEventsAfterALoadCountOnce() throws {
        // One run of the app sees everything; another quits after the morning,
        // relaunches, and replays the whole event file on top of its history.
        let continuous = Self.store(Self.morning + Self.afternoon)
        var relaunched = try Self.reloaded(Self.store(Self.morning))
        relaunched.apply(Self.morning + Self.afternoon)

        #expect(Self.records(relaunched) == Self.records(continuous))
        #expect(relaunched.sessions["alpha"]?.liveState == .working, "resumed by new events")
        #expect(relaunched.sessions["alpha"]?.endedAt == nil)
        #expect(relaunched.sessions["gamma"]?.liveState == .waiting)
        #expect(relaunched.sessions["gamma"]?.anchor == continuous.sessions["gamma"]?.anchor)
    }

    @Test func historyOutlivesARotatedEventFile() throws {
        // The morning's events rotated away: only the history remembers them.
        var relaunched = try Self.reloaded(Self.store(Self.morning))
        relaunched.apply(Self.afternoon)
        #expect(Self.records(relaunched) == Self.records(Self.store(Self.morning + Self.afternoon)))
    }

    // MARK: Merge

    @Test func mergeIsAUnionWhereTheLaterSessionWins() throws {
        var here = Self.store(Self.morning)
        // Another Mac: a newer alpha, an older beta, and delta, which is new here.
        let there = Self.store([
            event("PostToolUse", "Bash", at: 9000, session: "alpha", durationMS: 5000),
            event("PostToolUse", "Bash", at: 10, session: "beta", durationMS: 5000),
            event("SessionStart", "startup", at: 20, session: "delta"),
        ])
        let summary = here.merge(there.history(exportedAt: Date()))

        #expect(summary == HistoryMergeSummary(added: 1, replaced: 1, kept: 1))
        #expect(Set(here.sessions.keys) == ["alpha", "beta", "delta"])
        #expect(here.sessions["alpha"]?.lastEventAt == SessionStoreTests.date(9000))
        #expect(here.sessions["alpha"]?.workSeconds == 5)
        #expect(here.sessions["beta"]?.lastEventAt == SessionStoreTests.date(53), "the copy here was later")
    }

    @Test func mergeTieKeepsTheSessionHere() throws {
        var here = Self.store([event("PostToolUse", "Bash", at: 1, session: "x", durationMS: 1000)])
        let there = Self.store([event("PostToolUse", "Bash", at: 1, session: "x", durationMS: 9000)])
        #expect(here.merge(there.history(exportedAt: Date())) == HistoryMergeSummary(kept: 1))
        #expect(here.sessions["x"]?.workSeconds == 1)
    }

    @Test func mergeSkipsBrokenRecordsAndDuplicateIdsResolveTheSameWay() throws {
        var older = SessionRecord(try #require(Self.store(Self.morning).sessions["alpha"]))
        var newer = older
        newer.lastEventAt = older.lastEventAt.addingTimeInterval(100)
        newer.workSeconds = 99
        older.workSeconds = 1
        var broken = older
        broken.id = "broken"
        broken.anchor = [0, 0]
        var zero = older
        zero.id = "zero"
        zero.anchor = [0, 0, 0]

        let store = SessionStore(history: OrbHistory(exportedAt: Date(), sessions: [newer, older, broken, zero]))
        #expect(Set(store.sessions.keys) == ["alpha"])
        #expect(store.sessions["alpha"]?.workSeconds == 99)
    }

    @Test func importedSessionsDoNotDoubleCountTheEventFile() throws {
        // The import already counts alpha's morning; the event file here holds
        // the same events. Replaying them must not add to it.
        var here = SessionStore()
        here.merge(Self.store(Self.morning).history(exportedAt: Date()))
        here.apply(Self.morning)
        #expect(Self.records(here) == Self.records(Self.store(Self.morning)))
    }

    // MARK: Versions and bad files

    @Test func newerVersionIsRefused() throws {
        let data = Data(#"{"version":2,"exportedAt":0,"sessions":[],"somethingNew":true}"#.utf8)
        #expect(throws: HistoryError.newerVersion(2)) { try OrbHistory.decode(data) }
    }

    @Test func anOlderFileWithQuestionTextStillLoads() throws {
        // Files written before the peek was removed carry each session's
        // last question; it's read past and dropped.
        let data = Data(#"""
            {"version":1,"exportedAt":0,"sessions":[{"id":"old","anchor":[0,0,1],"startedAt":0,"lastEventAt":10,
            "questionCount":1,"questionTimes":[5],"workSeconds":30,"lastQuestion":"Ship it?","parentPID":100}]}
            """#.utf8)
        let history = try OrbHistory.decode(data)
        let session = try #require(history.sessions.first?.session)
        #expect(session.id == "old" && session.questionCount == 1 && session.workSeconds == 30)
        let resaved = try #require(try JSONSerialization.jsonObject(with: history.encoded()) as? [String: Any])
        #expect(((resaved["sessions"] as? [[String: Any]])?.first?["lastQuestion"]) == nil)
    }

    @Test(arguments: ["", "not json", "[]", #"{"sessions":[]}"#, #"{"version":1}"#, #"{"version":0,"exportedAt":0,"sessions":[]}"#])
    func unreadableDataIsRejected(_ text: String) {
        #expect(throws: HistoryError.unreadable) { try OrbHistory.decode(Data(text.utf8)) }
    }

    @Test func corruptFileIsMovedAsideAndTheAppStartsFresh() throws {
        let file = HistoryFile(url: try Self.tempDir().appendingPathComponent("history.json"))
        try Data("{ this is not a history".utf8).write(to: file.url)
        let now = Date(timeIntervalSince1970: 1_794_700_000.5)

        let outcome = file.load(now: now)
        let moved = file.corruptURL(at: now)
        #expect(outcome == .corrupt(movedTo: moved))
        #expect(moved.lastPathComponent == "history.corrupt-20261114T234640.500Z.json")
        #expect(!FileManager.default.fileExists(atPath: file.url.path))
        #expect(try String(contentsOf: moved, encoding: .utf8) == "{ this is not a history", "kept for inspection")

        // Fresh start: the next save and load work normally.
        #expect(file.load() == .missing)
        let history = Self.store(Self.morning).history(exportedAt: now)
        try file.save(history)
        #expect(file.load() == .loaded(history))
    }

    @Test func newerFileOnDiskIsLeftAlone() throws {
        let file = HistoryFile(url: try Self.tempDir().appendingPathComponent("history.json"))
        let newer = Data(#"{"version":7,"exportedAt":0,"sessions":[]}"#.utf8)
        try newer.write(to: file.url)
        #expect(file.load() == .newerVersion(7))
        #expect(FileManager.default.contents(atPath: file.url.path) == newer)
    }

    @Test func savesAtomicallyAndPrivately() throws {
        let dir = try Self.tempDir().appendingPathComponent("ClaudeOrb")
        let file = HistoryFile(url: dir.appendingPathComponent("history.json"))
        #expect(file.load() == .missing)
        try file.save(Self.store(Self.morning).history(exportedAt: Date()))
        try file.save(Self.store(Self.morning + Self.afternoon).history(exportedAt: Date()))

        guard case .loaded(let loaded) = file.load() else { Issue.record("expected a loaded history"); return }
        #expect(loaded.sessions.count == 3)
        let fileMode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int
        let dirMode = try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int
        #expect(fileMode == 0o600 && dirMode == 0o700)
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path) == ["history.json"], "no temp files left")
    }

    @Test func historyPath() {
        #expect(HistoryFile.url(environment: ["HOME": "/Users/x"]).path
            == "/Users/x/Library/Application Support/ClaudeOrb/history.json")
        #expect(HistoryFile.url(environment: [HistoryFile.environmentKey: "/tmp/h.json"]).path == "/tmp/h.json")
    }
}
