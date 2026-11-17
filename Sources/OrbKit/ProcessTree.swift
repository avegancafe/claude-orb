import Darwin
import Foundation

/// A session's `claude` process: whether it's still running, so a session
/// whose process is gone ends (`SessionStore.tick`).
public enum ProcessTree {
    /// Whether process `pid` is still running: `kill(pid, 0)` delivers no
    /// signal, it only checks. ESRCH means it's gone; any other answer
    /// (including EPERM, a process we may not signal) means it's there.
    public static func isRunning(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno != ESRCH
    }
}
