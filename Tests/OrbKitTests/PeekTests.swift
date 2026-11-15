import Foundation
import Testing
@testable import OrbKit

struct ProcessTreeTests {
    // The process trees seen on a real Mac, plus Terminal and tmux.
    static let parents: [Int32: Int32] = [
        500: 400, 400: 300, 300: 1,                // claude ← disclaimer ← Claude ← launchd
        900: 800, 800: 700, 700: 600, 600: 1,      // claude ← fish ← login ← Rex Server ← launchd
        950: 940, 940: 930, 930: 920, 920: 1,      // claude ← zsh ← login ← Terminal ← launchd
        50: 40, 40: 1,                             // claude ← tmux server ← launchd
    ]
    /// Running regular apps: pid → bundle id. The rex UI (610) isn't an
    /// ancestor of its shells; its background server (600) is.
    static let regularApps: [Int32: String] = [
        300: "com.anthropic.claudefordesktop",
        610: "com.superlogical.rex",
        920: "com.apple.Terminal",
        999: "com.superlogical",  // a shorter prefix that must lose to the longer match
    ]
    /// Bundles that executables live in, for processes that are in one.
    static let bundles: [Int32: String] = [
        300: "com.anthropic.claudefordesktop", 400: "com.anthropic.claudefordesktop",
        600: "com.superlogical.rex.server", 920: "com.apple.Terminal",
    ]

    static func host(_ pid: Int32, parents: [Int32: Int32] = parents, bundles: [Int32: String] = bundles) -> Int32? {
        ProcessTree.hostApp(
            from: pid, parentOf: { parents[$0] }, regularApps: regularApps, bundleIDOfProcess: { bundles[$0] })
    }

    @Test func findsTheDesktopApp() {
        #expect(ProcessTree.ancestry(of: 500, parentOf: { Self.parents[$0] }) == [500, 400, 300])
        #expect(Self.host(500) == 300)
    }

    @Test func findsATerminalThatOwnsItsShells() {
        #expect(Self.host(950) == 920)
    }

    @Test func findsATerminalThroughItsBackgroundServer() {
        // rex: the walk ends at Rex Server, whose bundle id extends rex's.
        #expect(Self.host(900) == 610)
    }

    @Test func findsNothingUnderTmux() {
        #expect(Self.host(50) == nil)
    }

    @Test func companionsMatchOnlyAtADot() {
        #expect(ProcessTree.companion(of: "com.superlogical.rex.server", among: Self.regularApps) == 610)
        #expect(ProcessTree.companion(of: "com.superlogical.rexx", among: Self.regularApps) == 999)
        #expect(ProcessTree.companion(of: "com.apple.Terminal", among: Self.regularApps) == nil, "not itself")
        #expect(ProcessTree.companion(of: "org.tmux", among: Self.regularApps) == nil)
    }

    @Test func readsTheBundleAnExecutableLivesIn() throws {
        let app = FileManager.default.temporaryDirectory
            .appendingPathComponent("orb-\(UUID().uuidString)/Rex Server.app/Contents")
        try FileManager.default.createDirectory(
            at: app.appendingPathComponent("MacOS"), withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": "com.superlogical.rex.server", "CFBundleExecutable": "rex"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: app.appendingPathComponent("Info.plist"))
        #expect(ProcessTree.bundleIdentifier(containing: app.appendingPathComponent("MacOS/rex").path)
            == "com.superlogical.rex.server")
        #expect(ProcessTree.bundleIdentifier(containing: "/opt/homebrew/bin/tmux") == nil)
    }

    @Test func stopsAtAGoneProcessOrALoop() {
        #expect(Self.host(12345, parents: [:], bundles: [:]) == nil)
        #expect(ProcessTree.ancestry(of: 10, parentOf: { [10: 11, 11: 10][$0] }) == [10, 11])
        let long = Dictionary(uniqueKeysWithValues: (2..<1000).map { (Int32($0), Int32($0 + 1)) })
        #expect(ProcessTree.ancestry(of: 2, parentOf: { long[$0] }).count == ProcessTree.maximumDepth)
    }

    @Test func neverWalksLaunchdOrNothing() {
        #expect(ProcessTree.ancestry(of: 1, parentOf: { _ in 0 }).isEmpty)
        #expect(ProcessTree.ancestry(of: 0, parentOf: { _ in 0 }).isEmpty)
    }

    @Test func readsRealParentsFromTheKernel() {
        // This test process has a live parent; a pid that can't exist has none.
        let me = getpid()
        #expect(ProcessTree.parentPID(of: me) == getppid())
        #expect(ProcessTree.parentPID(of: 99_999_999) == nil)
    }
}

struct AgentDirectoryTests {
    // The shape `claude agents --json` prints.
    static let json = Data(#"""
        [
          {"pid": 32698, "cwd": "/Users/k/workspace", "kind": "interactive", "startedAt": 1794686576712,
           "sessionId": "1f771eeb-780e-4bdb-ae34-49a8206b88f6", "name": "Claude Orb planning setup", "status": "busy"},
          {"pid": 49914, "sessionId": "b27b974a", "name": "  chore(Hammerspoon): update launcher  ", "status": "idle"},
          {"pid": 1, "sessionId": "no-name"},
          {"pid": 2, "sessionId": "blank-name", "name": "   "},
          {"pid": 3, "name": "no session id"},
          "not an object"
        ]
        """#.utf8)

    @Test func matchesSessionIdsToNames() {
        let names = AgentDirectory.names(fromJSON: Self.json)
        #expect(names == [
            "1f771eeb-780e-4bdb-ae34-49a8206b88f6": "Claude Orb planning setup",
            "b27b974a": "chore(Hammerspoon): update launcher",
        ])
    }

    @Test(arguments: ["", "not json", "{}", #"{"sessions":[]}"#])
    func malformedOutputMeansNoNames(_ text: String) {
        #expect(AgentDirectory.names(fromJSON: Data(text.utf8)).isEmpty)
    }

    @Test func fallsBackToTheFolderThenTheId() {
        let names = ["known": "Fix the login bug"]
        #expect(AgentDirectory.displayName(sessionID: "known", cwd: "/code/web", names: names) == "Fix the login bug")
        #expect(AgentDirectory.displayName(sessionID: "other", cwd: "/code/web/", names: names) == "web")
        #expect(AgentDirectory.displayName(sessionID: "abcdef123456", cwd: nil, names: names) == "abcdef12")
    }
}

struct PeekContentTests {
    static let waits: [(Double, String)] = [
        (0, "waiting <1m"), (59, "waiting <1m"), (60, "waiting 1m"), (210, "waiting 3m"),
        (3540, "waiting 59m"), (3600, "waiting 1h"), (3900, "waiting 1h 5m"),
        (86_400, "waiting 1d"), (97_320, "waiting 1d 3h"), (-30, "waiting <1m"),
    ]

    @Test(arguments: waits)
    func waitingText(_ seconds: Double, _ expected: String) {
        let since = Date(timeIntervalSince1970: 1_000_000)
        #expect(PeekContent.waitingText(since: since, now: since.addingTimeInterval(seconds)) == expected)
    }

    static func waitingStore(_ trigger: OrbEvent) -> SessionStore {
        var store = SessionStore()
        store.apply([
            event("SessionStart", "startup", at: 0, cwd: "/Users/k/workspace/claude-orb"),
            event("PreToolUse", "AskUserQuestion", at: 10, questions: ["An old, answered question?"], cwd: nil),
            event("PostToolUse", "AskUserQuestion", at: 20, durationMS: 10_000, cwd: nil),
            trigger,
        ])
        return store
    }

    @Test func showsTheExactQuestion() throws {
        let store = Self.waitingStore(
            event("PreToolUse", "AskUserQuestion", at: 30, questions: ["Rebase onto main or develop?"], cwd: nil))
        let session = try #require(store.sessions["s1"])
        let content = PeekContent(
            session: session, title: "Orb history", now: SessionStoreTests.date(30 + 3 * 60 + 5))
        #expect(content.title == "Orb history")
        #expect(content.folderName == "claude-orb")
        #expect(content.folderPath == "/Users/k/workspace/claude-orb")
        #expect(content.question == "Rebase onto main or develop?")
        #expect(content.waitingText == "waiting 3m")
    }

    @Test func aPermissionPromptNeverShowsAnOldQuestion() throws {
        let store = Self.waitingStore(event("PermissionRequest", "Bash", at: 30))
        let session = try #require(store.sessions["s1"])
        #expect(session.lastQuestion == "An old, answered question?")
        #expect(PeekContent(session: session, title: "x", now: Date()).question == "Wants permission to use Bash")
    }

    @Test func aLateNotificationPromptStillReadsAsPermission() throws {
        let store = Self.waitingStore(event("Notification", "permission_prompt", at: 30))
        let session = try #require(store.sessions["s1"])
        #expect(PeekContent(session: session, title: "x", now: Date()).question == "Wants your permission")
    }

    @Test func folderNames() {
        #expect(PeekContent.folderName("/a/b/claude-orb") == "claude-orb")
        #expect(PeekContent.folderName("/a/b/claude-orb/") == "claude-orb")
        #expect(PeekContent.folderName("/") == "/")
        #expect(PeekContent.folderName("") == nil)
        #expect(PeekContent.folderName(nil) == nil)
    }
}

struct PeekLifecycleTests {
    static func asking() -> SessionStore {
        var store = SessionStore()
        store.apply(event("PreToolUse", "AskUserQuestion", at: 0, questions: ["Ship it?"]))
        return store
    }

    @Test func staysOpenWhileTheSessionWaits() {
        var store = Self.asking()
        #expect(!PeekLifecycle.shouldClose(showing: "s1", in: store))
        // The permission Notification for the same wait doesn't end it.
        store.apply(event("Notification", "permission_prompt", at: 6))
        #expect(!PeekLifecycle.shouldClose(showing: "s1", in: store))
        // Nor does a subagent's tool call.
        store.apply(event("PostToolUse", "Read", at: 7, agent: "a1"))
        #expect(!PeekLifecycle.shouldClose(showing: "s1", in: store))
    }

    @Test(arguments: [
        event("PostToolUse", "AskUserQuestion", at: 30, durationMS: 30_000),  // answered
        event("UserPromptSubmit", at: 30),                                      // moved on
        event("Stop", at: 30),                                                  // interrupted turn ended
        event("SessionEnd", "other", at: 30),                                   // session gone
    ])
    func closesOnceTheSessionStopsWaiting(_ next: OrbEvent) {
        var store = Self.asking()
        store.apply(next)
        #expect(PeekLifecycle.shouldClose(showing: "s1", in: store))
        #expect(store.sessions["s1"]?.waitingReason == nil)
    }

    @Test func closesForAnUnknownSession() {
        #expect(PeekLifecycle.shouldClose(showing: "nobody", in: Self.asking()))
    }

    @Test func picksTheLatestWaitingSession() {
        var store = SessionStore()
        #expect(PeekLifecycle.latestWaiting(in: store) == nil)
        store.apply([
            event("PermissionRequest", "Bash", at: 0, session: "early"),
            event("PreToolUse", "AskUserQuestion", at: 50, session: "late", questions: ["Now?"]),
            event("PreToolUse", "Read", at: 60, session: "busy"),
        ])
        #expect(PeekLifecycle.latestWaiting(in: store)?.id == "late")
    }

    @Test func waitingReasonIsNotSaved() throws {
        let store = Self.asking()
        #expect(store.sessions["s1"]?.waitingReason == .question("Ship it?"))
        let reloaded = SessionStore(history: try OrbHistory.decode(store.history(exportedAt: Date()).encoded()))
        #expect(reloaded.sessions["s1"]?.waitingReason == nil)
    }
}
