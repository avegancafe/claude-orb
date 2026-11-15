import Foundation

/// Follows the event file: reads everything already there (the replay on
/// launch), then delivers each new event as orb-hook appends it.
///
/// The replay starts with the one rotated file orb-hook keeps
/// (`events.1.jsonl`), then the current file, so a rotation just before launch
/// loses nothing. While running, a rotation shows up as a rename of the file
/// being followed: the tail drains what's left of it, then follows the new one.
///
/// Also copes with the file not existing yet, a half-written last line and
/// truncation in place. Malformed lines are counted and skipped.
public final class EventTail {
    public let url: URL
    /// Called on `queue` with each batch of new events, in file order.
    public var onEvents: (([OrbEvent]) -> Void)?
    /// Called on `queue` once, after everything already on disk at start has
    /// been delivered (immediately if there's nothing to replay).
    public var onCaughtUp: (() -> Void)?
    /// Number of lines that couldn't be parsed and were skipped.
    public private(set) var skippedLines = 0

    private let queue: DispatchQueue
    /// The file being followed. Owned by `source` once opened: its cancel
    /// handler closes it.
    private var fd: Int32 = -1
    private var offset: UInt64 = 0
    private var splitter = LineSplitter()
    private var source: DispatchSourceFileSystemObject?
    private var retryTimer: DispatchSourceTimer?
    private var hasReplayedRotated = false
    private var hasCaughtUp = false
    /// How often to look for the file while it doesn't exist yet.
    private let retryInterval: DispatchTimeInterval

    public init(url: URL, queue: DispatchQueue = .main, retryInterval: DispatchTimeInterval = .seconds(1)) {
        self.url = url
        self.queue = queue
        self.retryInterval = retryInterval
    }

    deinit {
        source?.cancel()
        retryTimer?.cancel()
    }

    /// Starts following the file. Events already on disk are delivered first.
    public func start() {
        queue.async { self.openOrWait() }
    }

    public func stop() {
        queue.sync {
            source?.cancel()
            source = nil
            fd = -1
            retryTimer?.cancel()
            retryTimer = nil
        }
    }

    // MARK: - Internals (all on `queue`)

    private func openOrWait() {
        let opened = open(url.path, O_RDONLY)
        guard opened >= 0 else {
            replayRotatedOnce(skippingInode: nil)
            scheduleRetry()
            caughtUp()
            return
        }
        retryTimer?.cancel()
        retryTimer = nil
        fd = opened
        offset = 0
        splitter.reset()

        var info = stat()
        replayRotatedOnce(skippingInode: fstat(opened, &info) == 0 ? info.st_ino : nil)

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: opened, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
        source.setEventHandler { [weak self] in
            guard let self, let source = self.source else { return }
            if !source.data.intersection([.delete, .rename, .revoke]).isEmpty {
                // Rotated or removed: drain what's left, then follow the new file.
                self.readNew()
                self.reopen()
            } else {
                self.readNew()
            }
        }
        source.setCancelHandler { close(opened) }
        self.source = source
        source.resume()
        readNew()
        caughtUp()
    }

    /// At launch only: replays the rotated file before the current one. Skipped
    /// when it's the very file just opened (a rotation landed in between).
    private func replayRotatedOnce(skippingInode inode: ino_t?) {
        guard !hasReplayedRotated else { return }
        hasReplayedRotated = true
        let rotated = EventFile.rotatedURL(for: url)
        var info = stat()
        guard stat(rotated.path, &info) == 0 else { return }
        if let inode, info.st_ino == inode { return }
        guard let data = FileManager.default.contents(atPath: rotated.path) else { return }
        var lines = LineSplitter()
        deliver(lines.append(data))
    }

    private func caughtUp() {
        guard !hasCaughtUp else { return }
        hasCaughtUp = true
        onCaughtUp?()
    }

    private func reopen() {
        source?.cancel()  // its cancel handler closes the old descriptor
        source = nil
        fd = -1
        openOrWait()
    }

    private func scheduleRetry() {
        guard retryTimer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + retryInterval, repeating: retryInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            if FileManager.default.fileExists(atPath: self.url.path) {
                self.retryTimer?.cancel()
                self.retryTimer = nil
                self.openOrWait()
            }
        }
        retryTimer = timer
        timer.resume()
    }

    private func readNew() {
        guard fd >= 0 else { return }
        var info = stat()
        if fstat(fd, &info) == 0, UInt64(info.st_size) < offset {
            // Truncated in place: start over from the top.
            offset = 0
            splitter.reset()
        }

        var lines: [Data] = []
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, off_t(offset)) }
            guard count > 0 else { break }
            offset += UInt64(count)
            lines += splitter.append(Data(buffer[0..<count]))
        }
        deliver(lines)
    }

    private func deliver(_ lines: [Data]) {
        var events: [OrbEvent] = []
        for line in lines {
            if let event = OrbEvent.parse(line: line) {
                events.append(event)
            } else {
                skippedLines += 1
            }
        }
        if !events.isEmpty { onEvents?(events) }
    }
}
