import Foundation
import simd
import Testing
@testable import OrbKit

/// Builds an event `seconds` after a fixed start, for session `session`.
func event(
    _ name: String, _ detail: String? = nil, at seconds: Double, session: String = "s1",
    durationMS: Int? = nil, questions: [String] = [], agent: String? = nil, ppid: Int32 = 100,
    cwd: String? = "/tmp/project"
) -> OrbEvent {
    OrbEvent(
        time: SessionStoreTests.start + UInt64(seconds * 1_000_000_000), parentPID: ppid, sessionID: session,
        name: name, detail: detail, cwd: cwd, durationMS: durationMS, questions: questions, agentID: agent)
}

struct SessionStoreTests {
    static let start: UInt64 = 1_794_699_511_000_000_000
    static func date(_ seconds: Double) -> Date {
        Date(timeIntervalSince1970: TimeInterval(start) / 1e9 + seconds)
    }

    func state(_ store: SessionStore, _ id: String = "s1") -> LiveState? {
        store.sessions[id]?.liveState
    }

    @Test func sessionStartCreatesAStillSessionWithAnAnchor() throws {
        var store = SessionStore()
        let changes = store.apply(event("SessionStart", "startup", at: 0, ppid: 4242))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .done)
        #expect(session.startedAt == Self.date(0))
        #expect(session.parentPID == 4242)
        #expect(session.cwd == "/tmp/project")
        #expect(abs(simd_length(session.anchor) - 1) < 1e-9)
        #expect(changes == [LiveStateChange(sessionID: "s1", from: nil, to: .done, at: Self.date(0))])
    }

    @Test func aSessionIsCreatedFromAnyFirstEvent() {
        var store = SessionStore()
        store.apply(event("PreToolUse", "Read", at: 0))
        #expect(state(store) == .working)
    }

    @Test(arguments: ["UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure"])
    func workEventsStartWorking(_ name: String) {
        var store = SessionStore()
        store.apply(event("SessionStart", "startup", at: 0))
        let changes = store.apply(event(name, name == "UserPromptSubmit" ? nil : "Bash", at: 1))
        #expect(state(store) == .working)
        #expect(changes == [LiveStateChange(sessionID: "s1", from: .done, to: .working, at: Self.date(1))])
    }

    @Test(arguments: [
        ("PreToolUse", "AskUserQuestion"),
        ("PermissionRequest", "Bash"),
        ("Notification", "permission_prompt"),
    ])
    func questionsStartWaiting(_ name: String, _ detail: String) throws {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event(name, detail, at: 5))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .waiting)
        #expect(session.waitingSince == Self.date(5))
        #expect(session.questionCount == 1)
        #expect(session.questionTimes == [Self.date(5)])
    }

    @Test(arguments: [
        ("UserPromptSubmit", nil),
        ("PreToolUse", "Read"),
        ("PostToolUse", "AskUserQuestion"),
        ("PostToolUseFailure", "Bash"),
    ] as [(String, String?)])
    func workEndsWaiting(_ name: String, _ detail: String?) throws {
        var store = SessionStore()
        store.apply(event("PreToolUse", "AskUserQuestion", at: 0))
        let changes = store.apply(event(name, detail, at: 30))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .working)
        #expect(session.waitingSince == nil)
        #expect(changes == [LiveStateChange(sessionID: "s1", from: .waiting, to: .working, at: Self.date(30))])
    }

    @Test func stopEndsWaiting() throws {
        var store = SessionStore()
        store.apply(event("PermissionRequest", "Bash", at: 0))
        store.apply(event("Stop", at: 10))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .done)
        #expect(session.waitingSince == nil)
    }

    @Test(arguments: ["Stop", "StopFailure", "SessionEnd"])
    func stoppingGoesDone(_ name: String) {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        let changes = store.apply(event(name, at: 3))
        #expect(state(store) == .done)
        #expect(changes == [LiveStateChange(sessionID: "s1", from: .working, to: .done, at: Self.date(3))])
        #expect((store.sessions["s1"]?.endedAt != nil) == (name == "SessionEnd"))
    }

    @Test func aDoneSessionWorksAgainOnNewWork() {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event("Stop", at: 5))
        store.apply(event("UserPromptSubmit", at: 50))
        #expect(state(store) == .working)
    }

    @Test func idleNotificationsDontWakeADoneSession() {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event("Stop", at: 5))
        store.apply(event("Notification", "idle_prompt", at: 65))
        store.apply(event("SubagentStop", at: 66))
        #expect(state(store) == .done)
    }

    @Test func anEndedSessionStaysDoneUntilResumed() throws {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event("SessionEnd", "prompt_input_exit", at: 5))
        store.apply(event("UserPromptSubmit", at: 6))
        store.apply(event("PermissionRequest", "Bash", at: 7))
        #expect(state(store) == .done)
        #expect(store.sessions["s1"]?.questionCount == 0)

        let anchor = try #require(store.sessions["s1"]?.anchor)
        store.apply(event("SessionStart", "resume", at: 100, ppid: 555))
        store.apply(event("UserPromptSubmit", at: 101, ppid: 555))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .working)
        #expect(session.endedAt == nil)
        #expect(session.anchor == anchor)
        #expect(session.parentPID == 555)
    }

    @Test func oneWaitRaisesOnePeak() throws {
        // A PermissionRequest is followed ~6 s later by Notification
        // permission_prompt for the same prompt.
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event("PermissionRequest", "Bash", at: 1))
        store.apply(event("Notification", "permission_prompt", at: 7))
        var session = try #require(store.sessions["s1"])
        #expect(session.questionCount == 1)
        #expect(session.waitingSince == Self.date(1))

        store.apply(event("PostToolUse", "Bash", at: 20))
        store.apply(event("PreToolUse", "AskUserQuestion", at: 30, questions: ["Which colour?"]))
        session = try #require(store.sessions["s1"])
        #expect(session.questionCount == 2)
        #expect(session.questionTimes == [Self.date(1), Self.date(30)])
        #expect(session.lastQuestion == "Which colour?")
    }

    @Test func silentWorkTimesOut() {
        var store = SessionStore()
        store.apply(event("PreToolUse", "Bash", at: 0))
        #expect(store.tick(now: Self.date(119)).isEmpty)
        #expect(state(store) == .working)
        let changes = store.tick(now: Self.date(130))
        #expect(state(store) == .done)
        #expect(changes == [LiveStateChange(sessionID: "s1", from: .working, to: .done, at: Self.date(120))])
        #expect(store.sessions["s1"]?.endedAt == nil)
        // Not ended, so new work brings it back.
        store.apply(event("UserPromptSubmit", at: 200))
        #expect(state(store) == .working)
    }

    @Test func aSessionWhoseProcessHasGoneEnds() {
        var store = SessionStore()
        store.apply(event("PreToolUse", "Bash", at: 0, ppid: 4242))
        store.apply(event("PreToolUse", "Bash", at: 0, session: "s2", ppid: 5151))
        // Its process still running: still going.
        #expect(store.tick(now: Self.date(5), isRunning: { _ in true }).isEmpty)
        #expect(store.sessions["s1"]?.endedAt == nil)
        // Then 4242 goes away (a crash, a closed terminal): s1 ends now.
        let changes = store.tick(now: Self.date(15), isRunning: { $0 != 4242 })
        #expect(store.sessions["s1"]?.endedAt == Self.date(15))
        #expect(state(store) == .done)
        #expect(changes == [LiveStateChange(sessionID: "s1", from: .working, to: .done, at: Self.date(15))])
        #expect(store.sessions["s2"]?.endedAt == nil)
        // Already ended: no change the next time round.
        #expect(store.tick(now: Self.date(25), isRunning: { $0 != 4242 }).isEmpty)
    }

    @Test func aSessionSilentForTooLongEnds() {
        var store = SessionStore()
        // No known process: only the silence can end it.
        store.apply(event("Stop", at: 0, ppid: 0))
        let limit = SessionStore.silenceLimit
        store.tick(now: Self.date(limit - 1), isRunning: { _ in false })
        #expect(store.sessions["s1"]?.endedAt == nil)
        store.tick(now: Self.date(limit + 60), isRunning: { _ in false })
        #expect(store.sessions["s1"]?.endedAt == Self.date(limit))
    }

    @Test func aSessionEndedBySilenceWakesOnItsNextEvent() throws {
        // A long-running session (e.g. in the desktop app) goes quiet past the
        // silence limit and is ended, but its process lives on and it talks
        // again: it's evidently alive, so it reopens and can wait again.
        var store = SessionStore()
        store.apply(event("Stop", at: 0, ppid: 0))
        let limit = SessionStore.silenceLimit
        store.tick(now: Self.date(limit + 60), isRunning: { _ in false })
        let anchor = try #require(store.sessions["s1"]?.anchor)
        #expect(store.sessions["s1"]?.endedAt != nil)

        store.apply(event("UserPromptSubmit", at: limit + 100, ppid: 777))
        #expect(store.sessions["s1"]?.endedAt == nil)
        #expect(state(store) == .working)
        store.apply(event("PreToolUse", "AskUserQuestion", at: limit + 101, questions: ["Now?"], ppid: 777))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .waiting)
        #expect(session.anchor == anchor)
    }

    @Test func aSessionEndedByAGoneProcessWakesOnItsNextEvent() {
        var store = SessionStore()
        store.apply(event("PreToolUse", "Bash", at: 0, ppid: 4242))
        store.tick(now: Self.date(15), isRunning: { _ in false })
        #expect(store.sessions["s1"]?.endedAt == Self.date(15))
        // A late event from before the end doesn't count...
        store.apply(event("PostToolUse", "Bash", at: 10, ppid: 4242))
        #expect(store.sessions["s1"]?.endedAt == Self.date(15))
        // ...but one after it does.
        store.apply(event("PermissionRequest", "Bash", at: 20, ppid: 4242))
        #expect(store.sessions["s1"]?.endedAt == nil)
        #expect(state(store) == .waiting)
    }

    @Test func aHistoryRecordEndedBeforeItsLastEventLoadsOpen() throws {
        var session = OrbSession(id: "s1", anchor: [0, 0, 1], at: Self.date(0), parentPID: 1, cwd: nil)
        session.lastEventAt = Self.date(500)
        session.endedAt = Self.date(100)
        #expect(SessionRecord(session).session?.endedAt == nil)
        session.endedAt = Self.date(600)
        #expect(SessionRecord(session).session?.endedAt == Self.date(600))
        // An explicit SessionEnd stays ended whatever came after.
        session.endedAt = Self.date(100)
        session.endedBySessionEnd = true
        let record = SessionRecord(session)
        let decoded = try JSONDecoder().decode(SessionRecord.self, from: JSONEncoder().encode(record))
        #expect(decoded.session?.endedAt == Self.date(100))
    }

    @Test func aWaitingSessionWhoseProcessHasGoneStopsWaiting() {
        var store = SessionStore()
        store.apply(event("PreToolUse", "AskUserQuestion", at: 0, ppid: 4242))
        store.tick(now: Self.date(10), isRunning: { _ in false })
        #expect(state(store) == .done)
        #expect(store.sessions["s1"]?.waitingSince == nil)
        #expect(store.sessions["s1"]?.endedAt != nil)
    }

    @Test func theProcessCheckerSeesThisProcessAndNotANonsensePID() {
        #expect(ProcessTree.isRunning(getpid()))
        #expect(!ProcessTree.isRunning(0))
        #expect(!ProcessTree.isRunning(99_999_999))
    }

    @Test func waitingDoesntTimeOut() {
        var store = SessionStore()
        store.apply(event("PreToolUse", "AskUserQuestion", at: 0))
        store.tick(now: Self.date(3600))
        #expect(state(store) == .waiting)
    }

    @Test func replayNoticesATimeoutBetweenEvents() {
        // No tick ran between these (as when replaying the event file).
        var store = SessionStore()
        store.apply(event("PreToolUse", "Bash", at: 0))
        let changes = store.apply(event("PostToolUse", "Bash", at: 500))
        #expect(changes == [
            LiveStateChange(sessionID: "s1", from: .working, to: .done, at: Self.date(120)),
            LiveStateChange(sessionID: "s1", from: .done, to: .working, at: Self.date(500)),
        ])
    }

    @Test func subagentEventsCountAsWorkButNeverChangeWaiting() throws {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event("PermissionRequest", "Bash", at: 1))
        store.apply(event("PreToolUse", "Read", at: 2, agent: "a1"))
        store.apply(event("PostToolUse", "Read", at: 3, durationMS: 4000, agent: "a1"))
        store.apply(event("PermissionRequest", "Edit", at: 4, agent: "a1"))
        store.apply(event("Stop", at: 5, agent: "a1"))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .waiting)
        #expect(session.waitingSince == Self.date(1))
        #expect(session.questionCount == 1)
        #expect(session.workSeconds == SessionStore.workPerPrompt + 4)
        #expect(session.lastEventAt == Self.date(5))
    }

    @Test func aSubagentsQuestionDoesntMakeItsParentWait() throws {
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.apply(event("PreToolUse", "AskUserQuestion", at: 1, questions: ["Which file?"], agent: "a1"))
        let session = try #require(store.sessions["s1"])
        #expect(session.liveState == .working)
        #expect(session.waitingSince == nil)
        #expect(session.questionCount == 0)
        #expect(session.lastQuestion == nil)
    }

    @Test func subagentWorkWakesAStillSession() {
        // The parent went still while its subagent ran a long tool.
        var store = SessionStore()
        store.apply(event("UserPromptSubmit", at: 0))
        store.tick(now: Self.date(200))
        #expect(state(store) == .done)
        store.apply(event("PostToolUse", "Bash", at: 300, agent: "a1"))
        #expect(state(store) == .working)
        // But not once the session has ended.
        store.apply(event("SessionEnd", "other", at: 301))
        store.apply(event("PostToolUse", "Bash", at: 302, agent: "a1"))
        #expect(state(store) == .done)
    }

    @Test func workAddsUpDurationsAndFixedAmounts() throws {
        var store = SessionStore()
        store.apply([
            event("UserPromptSubmit", at: 0),
            event("PreToolUse", "Bash", at: 1),
            event("PostToolUse", "Bash", at: 3, durationMS: 2500),
            event("PostToolUseFailure", "Bash", at: 4),
            event("PreToolUse", "AskUserQuestion", at: 5),
            event("PostToolUse", "AskUserQuestion", at: 60, durationMS: 55_000),
        ])
        let session = try #require(store.sessions["s1"])
        #expect(session.workSeconds == SessionStore.workPerPrompt + 2.5 + SessionStore.workPerToolWithoutDuration)
    }

    @Test func replayingTheSameEventsChangesNothing() {
        let events = [
            event("SessionStart", "startup", at: 0),
            event("UserPromptSubmit", at: 1),
            event("PostToolUse", "Bash", at: 2, durationMS: 1500),
            event("PermissionRequest", "Bash", at: 3),
            event("SessionStart", "startup", at: 3, session: "s2"),
            event("PostToolUse", "Edit", at: 4, durationMS: 300),
            event("UserPromptSubmit", at: 4, session: "s2"),
            event("Stop", at: 6),
        ]
        var once = SessionStore()
        once.apply(events)
        var twice = SessionStore()
        twice.apply(events)
        let changes = twice.apply(events)
        #expect(changes.isEmpty)
        #expect(once == twice)
        #expect(twice.sessions.count == 2)
        #expect(twice.sessions["s1"]?.workSeconds == SessionStore.workPerPrompt + 1.5 + 0.3)
    }

    @Test func aFreshStoreGivesTheSameAnchors() throws {
        // Same events, fresh store: same anchors (and see AnchorTests for a
        // fixed value that pins them across launches).
        var a = SessionStore()
        a.apply([event("SessionStart", at: 0, session: "alpha"), event("SessionStart", at: 1, session: "beta")])
        var b = SessionStore()
        b.apply([event("SessionStart", at: 0, session: "alpha"), event("SessionStart", at: 1, session: "beta")])
        #expect(a.sessions["alpha"]?.anchor == b.sessions["alpha"]?.anchor)
        #expect(a.sessions["beta"]?.anchor == b.sessions["beta"]?.anchor)
    }
}
