import Darwin
import Foundation

/// Walks up the process tree from a session's `claude` process, to find the
/// app it runs in (Claude desktop, a terminal) so "Jump to session" can bring
/// that app forward.
///
/// On a typical Mac the chain is `claude ← disclaimer ← Claude` (the desktop
/// app) or `claude ← fish ← login ← <terminal>`.
public enum ProcessTree {
    /// Whether process `pid` is still running: `kill(pid, 0)` delivers no
    /// signal, it only checks. ESRCH means it's gone; any other answer
    /// (including EPERM, a process we may not signal) means it's there.
    public static func isRunning(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno != ESRCH
    }

    /// Stops runaway walks: real chains are a handful of processes deep.
    public static let maximumDepth = 32

    /// `pid` and its ancestors, nearest first. Stops at launchd (pid 1), at a
    /// process whose parent is unknown, or at a loop.
    public static func ancestry(of pid: Int32, parentOf: (Int32) -> Int32?) -> [Int32] {
        var chain: [Int32] = []
        var seen: Set<Int32> = []
        var current = pid
        while current > 1, chain.count < maximumDepth, seen.insert(current).inserted {
            chain.append(current)
            guard let parent = parentOf(current) else { break }
            current = parent
        }
        return chain
    }

    /// The app to bring forward for a session whose `claude` process is `pid`.
    ///
    /// 1. The nearest ancestor that is itself a regular app (`regularApps`,
    ///    pid → bundle id), e.g. Claude desktop or Terminal.
    /// 2. Otherwise, a companion app: some terminals run their shells under a
    ///    background server bundled apart from the app you see (rex runs them
    ///    under "Rex Server.app", `com.superlogical.rex.server`, whose parent
    ///    is launchd). If an ancestor's executable belongs to a bundle whose id
    ///    extends a running regular app's id at a dot (`com.superlogical.rex`
    ///    + `.server`), that app is the one to bring forward.
    ///
    /// Nil when neither finds anything (e.g. tmux).
    public static func hostApp(
        from pid: Int32,
        parentOf: (Int32) -> Int32?,
        regularApps: [Int32: String],
        bundleIDOfProcess: (Int32) -> String?
    ) -> Int32? {
        let chain = ancestry(of: pid, parentOf: parentOf)
        if let direct = chain.first(where: { regularApps[$0] != nil }) { return direct }
        for ancestor in chain {
            guard let helperID = bundleIDOfProcess(ancestor),
                  let companion = companion(of: helperID, among: regularApps)
            else { continue }
            return companion
        }
        return nil
    }

    /// The running regular app whose bundle id `helperID` extends at a dot,
    /// preferring the longest match. A helper never matches itself.
    static func companion(of helperID: String, among apps: [Int32: String]) -> Int32? {
        apps.filter { helperID.hasPrefix($0.value + ".") }
            .max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
    }

    /// The bundle id of the `.app` that contains `executablePath`, e.g.
    /// `…/Rex Server.app/Contents/MacOS/rex` → `com.superlogical.rex.server`.
    public static func bundleIdentifier(containing executablePath: String) -> String? {
        var url = URL(fileURLWithPath: executablePath)
        while url.pathComponents.count > 1 {
            url.deleteLastPathComponent()
            if url.pathExtension == "app" { return Bundle(url: url)?.bundleIdentifier }
        }
        return nil
    }

    /// A live process's executable path, from the kernel (`proc_pidpath`).
    public static func executablePath(of pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(cString: buffer)
    }

    /// The parent of a live process, from the kernel (sysctl `KERN_PROC_PID`),
    /// not by running `ps`. Nil if the process is gone.
    public static func parentPID(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        let parent = info.kp_eproc.e_ppid
        return parent > 0 ? parent : nil
    }
}
