import Foundation

/// Follows the event file: reads everything already in it (the replay on
/// launch), then delivers each new event as orb-hook appends it.
///
/// Copes with the file not existing yet, with a half-written last line, with
/// the file being truncated, and with it being replaced (deleted or renamed).
/// Malformed lines are counted and skipped.
public final class EventTail {
    public let url: URL
    /// Called on `queue` with each batch of new events, in file order.
    public var onEvents: (([OrbEvent]) -> Void)?
    /// Called on `queue` once, after everything already in the file at start
    /// has been delivered (immediately if the file doesn't exist yet).
    public var onCaughtUp: (() -> Void)?
    /// Number of lines that couldn't be parsed and were skipped.
    public private(set) var skippedLines = 0

    private let queue: DispatchQueue
    private var fd: Int32 = -1
    private var offset: UInt64 = 0
    private var splitter = LineSplitter()
    private var source: DispatchSourceFileSystemObject?
    private var retryTimer: DispatchSourceTimer?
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
        if fd >= 0 { close(fd) }
    }

    /// Starts following the file. Events already in it are delivered first.
    public func start() {
        queue.async { self.openOrWait() }
    }

    public func stop() {
        queue.sync {
            source?.cancel()
            source = nil
            retryTimer?.cancel()
            retryTimer = nil
        }
    }

    // MARK: - Internals (all on `queue`)

    private func openOrWait() {
        let opened = open(url.path, O_RDONLY)
        guard opened >= 0 else {
            scheduleRetry()
            caughtUp()
            return
        }
        retryTimer?.cancel()
        retryTimer = nil
        fd = opened
        offset = 0
        splitter.reset()

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: queue)
        source.setEventHandler { [weak self] in
            guard let self, let source = self.source else { return }
            let events = source.data
            if !events.intersection([.delete, .rename, .revoke]).isEmpty {
                // Rotated or removed: drain what's left, then follow the new file.
                self.readNew()
                self.reopen()
            } else {
                self.readNew()
            }
        }
        source.setCancelHandler { [fd = opened] in close(fd) }
        self.source = source
        source.resume()
        readNew()
        caughtUp()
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
            // Truncated: start over from the top.
            offset = 0
            splitter.reset()
        }

        var events: [OrbEvent] = []
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes { pread(fd, $0.baseAddress, $0.count, off_t(offset)) }
            guard count > 0 else { break }
            offset += UInt64(count)
            for line in splitter.append(Data(buffer[0..<count])) {
                if let event = OrbEvent.parse(line: line) {
                    events.append(event)
                } else {
                    skippedLines += 1
                }
            }
        }
        if !events.isEmpty { onEvents?(events) }
    }
}
