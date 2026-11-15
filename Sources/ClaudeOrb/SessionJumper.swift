import AppKit
import OrbKit

/// "Jump to session", best effort: finds the app a session's `claude` process
/// runs in (Claude desktop, a terminal) by walking up its parent processes,
/// and brings that app forward. It can't pick the exact tab or window.
enum SessionJumper {
    /// The app that hosts the `claude` process `pid` (see
    /// `ProcessTree.hostApp`). Never this app. Nil if there's none, e.g. the
    /// process is gone or runs under tmux.
    static func hostApp(forClaudePID pid: Int32) -> NSRunningApplication? {
        guard pid > 1 else { return nil }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        var regularApps: [Int32: String] = [:]
        for app in NSWorkspace.shared.runningApplications
        where app.activationPolicy == .regular && app.processIdentifier != ownPID {
            if let id = app.bundleIdentifier { regularApps[app.processIdentifier] = id }
        }
        let found = ProcessTree.hostApp(
            from: pid, parentOf: ProcessTree.parentPID(of:), regularApps: regularApps,
            bundleIDOfProcess: { ProcessTree.executablePath(of: $0).flatMap(ProcessTree.bundleIdentifier(containing:)) })
        return found.flatMap(NSRunningApplication.init(processIdentifier:))
    }

    /// Brings the session's app forward. Returns false, and does nothing, when
    /// no app was found.
    @discardableResult
    static func jump(toClaudePID pid: Int32) -> Bool {
        guard let app = hostApp(forClaudePID: pid) else { return false }
        return app.activate()
    }
}
