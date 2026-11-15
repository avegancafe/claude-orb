import AppKit
import OrbKit

/// The peek: the small panel a pin opens for a waiting session. It shows the
/// session's name, project folder, the exact question, how long it has waited,
/// and a way to jump to the session.
///
/// It's transient: a click outside or Esc closes it, and so does the session
/// no longer waiting (answered, moved on or ended). While it's open,
/// `isPeekOpen` is true so the renderer can hold the orb's rotation; the warble
/// keeps going.
///
/// Colour discipline: system text colours plus orange. No red: that's the pin's.
final class PeekController: NSObject, NSPopoverDelegate {
    /// True while a peek is showing.
    private(set) var isPeekOpen = false {
        didSet { if isPeekOpen != oldValue { onOpenChanged?(isPeekOpen) } }
    }
    /// Called with `isPeekOpen` whenever it changes.
    var onOpenChanged: ((Bool) -> Void)?

    private let names = AgentNames()
    private var popover: NSPopover?
    private var content: PeekViewController?
    private var shownSession: OrbSession?
    private var knownNames: [String: String] = [:]
    /// Keeps "waiting Nm" current while the peek is open.
    private var refreshTimer: Timer?
    /// Closes the peek on Esc, whatever holds focus inside it.
    private var escapeMonitor: Any?

    /// Opens the peek for `session`, pointing at `rect` in `view`'s
    /// coordinates (a pin's spot on the orb). Replaces any open peek.
    func show(session: OrbSession, at rect: NSRect, in view: NSView) {
        close()
        guard session.liveState == .waiting else { return }

        let controller = PeekViewController()
        controller.onJump = { [weak self] in self?.jump() }
        controller.onEscape = { [weak self] in self?.close() }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.contentViewController = controller
        popover.delegate = self

        shownSession = session
        content = controller
        self.popover = popover
        render()

        // An accessory app isn't active, so its popover gets neither Esc nor
        // outside clicks until it is. The orb's own panel still never becomes
        // key, so this only brings the peek forward.
        NSApp.activate()
        popover.show(relativeTo: rect, of: view, preferredEdge: .maxY)
        popover.contentViewController?.view.window?.makeKey()
        isPeekOpen = true

        refreshTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.render() }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard event.keyCode == 53 else { return event }  // Esc
            self?.close()
            return nil
        }
        names.lookup { [weak self] names in
            self?.knownNames = names
            self?.render()
        }
    }

    /// Follows the sessions: closes the peek once its session stops waiting,
    /// otherwise refreshes what it shows.
    func sessionsChanged(_ store: SessionStore) {
        guard let shown = shownSession else { return }
        if PeekLifecycle.shouldClose(showing: shown.id, in: store) {
            close()
        } else if let session = store.sessions[shown.id] {
            shownSession = session
            render()
        }
    }

    func close() {
        refreshTimer?.invalidate()
        refreshTimer = nil
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        popover?.performClose(nil)
        popover = nil
        content = nil
        shownSession = nil
        isPeekOpen = false
    }

    func popoverDidClose(_ notification: Notification) {
        // Closed by AppKit (an outside click); tidy up our side too.
        if (notification.object as? NSPopover) === popover { close() }
    }

    private func render() {
        guard let session = shownSession, let content else { return }
        let title = AgentDirectory.displayName(sessionID: session.id, cwd: session.cwd, names: knownNames)
        content.show(PeekContent(session: session, title: title, now: Date()))
    }

    private func jump() {
        guard let session = shownSession else { return }
        // Best effort: if no app is found, the button simply does nothing.
        if SessionJumper.jump(toClaudePID: session.parentPID) { close() }
    }
}

/// The peek's view: plain labels in a stack.
final class PeekViewController: NSViewController {
    var onJump: (() -> Void)?
    var onEscape: (() -> Void)?

    private let titleLabel = NSTextField(labelWithString: "")
    private let folderLabel = NSTextField(labelWithString: "")
    private let pathLabel = NSTextField(labelWithString: "")
    private let questionLabel = NSTextField(wrappingLabelWithString: "")
    private let waitingLabel = NSTextField(labelWithString: "")
    private static let width: CGFloat = 300

    override func loadView() {
        titleLabel.font = .boldSystemFont(ofSize: NSFont.systemFontSize + 1)
        titleLabel.lineBreakMode = .byTruncatingTail
        folderLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        folderLabel.textColor = .secondaryLabelColor
        pathLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        pathLabel.textColor = .tertiaryLabelColor
        pathLabel.lineBreakMode = .byTruncatingMiddle
        questionLabel.font = .systemFont(ofSize: NSFont.systemFontSize)
        questionLabel.textColor = .labelColor
        questionLabel.preferredMaxLayoutWidth = Self.width
        questionLabel.isSelectable = true
        waitingLabel.font = .systemFont(ofSize: NSFont.smallSystemFontSize, weight: .medium)
        waitingLabel.textColor = .systemOrange

        let jump = NSButton(title: "Jump to session", target: self, action: #selector(jumpPressed))
        jump.bezelStyle = .push
        jump.keyEquivalent = "\r"

        let footer = NSStackView(views: [waitingLabel, NSView(), jump])
        footer.orientation = .horizontal
        footer.alignment = .centerY

        let stack = NSStackView(views: [titleLabel, folderLabel, pathLabel, questionLabel, footer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        stack.setCustomSpacing(12, after: pathLabel)
        stack.setCustomSpacing(12, after: questionLabel)
        stack.edgeInsets = NSEdgeInsets(top: 14, left: 16, bottom: 14, right: 16)
        stack.translatesAutoresizingMaskIntoConstraints = false
        for view in [titleLabel, pathLabel, questionLabel, footer] {
            view.widthAnchor.constraint(equalToConstant: Self.width).isActive = true
        }
        view = stack
    }

    func show(_ content: PeekContent) {
        _ = view
        titleLabel.stringValue = content.title
        folderLabel.stringValue = content.folderName ?? ""
        folderLabel.isHidden = content.folderName == nil || content.folderName == content.title
        pathLabel.stringValue = content.folderPath ?? ""
        pathLabel.isHidden = content.folderPath == nil
        questionLabel.stringValue = content.question
        waitingLabel.stringValue = content.waitingText
    }

    @objc private func jumpPressed() { onJump?() }

    override func cancelOperation(_ sender: Any?) { onEscape?() }
}
