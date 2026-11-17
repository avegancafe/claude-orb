import AppKit
import OrbKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = OrbSettings()
    private var panel: OrbPanel!
    private var orbView: OrbView!
    // Held strongly: a released status item disappears from the menu bar.
    private var statusItem: NSStatusItem!
    private let eventLogger = EventLogger()
    /// The peek. A click on a waiting session's pin opens it (so can the
    /// debug menu).
    let peek = PeekController()
    /// Shows the debug menu items. Set `CLAUDE_ORB_DEBUG=1` to get them.
    private let debugMenu = ProcessInfo.processInfo.environment["CLAUDE_ORB_DEBUG"] == "1"

    func applicationDidFinishLaunching(_ notification: Notification) {
        eventLogger.start()

        let size = settings.size.points
        let frame = OrbPlacement.frame(size: size, saved: settings.placement, screens: NSScreen.orbInfos)
            ?? NSRect(x: 0, y: 0, width: size, height: size)

        panel = OrbPanel(contentRect: frame)
        panel.level = settings.level.windowLevel
        guard let view = OrbView(orbFrame: NSRect(origin: .zero, size: frame.size), theme: settings.theme) else {
            let alert = NSAlert()
            alert.messageText = "Claude Orb needs Metal"
            alert.informativeText = "No Metal device was found, so the orb can't be drawn."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        orbView = view
        orbView.fluidModel = settings.fluid
        orbView.autoresizingMask = [.width, .height]
        orbView.onMoved = { [weak self] in self?.savePlacement() }
        // Turning the orb would carry the pin out from under the peek's arrow.
        orbView.onTurnStarted = { [weak self] in self?.peek.close() }
        let erosionScale = OrbMarks.erosionScale()
        orbView.markSource = { [eventLogger] now in
            guard eventLogger.isReady else { return nil }
            return OrbMarks.marks(from: eventLogger.store.sessions.values, now: now, erosionScale: erosionScale)
        }
        panel.contentView = orbView
        panel.orderFrontRegardless()

        peek.onOpenChanged = { [weak self] isOpen in self?.orbView.pausesRotation = isOpen }
        eventLogger.onSessionsChanged = { [weak self] store in self?.peek.sessionsChanged(store) }
        orbView.onPinClicked = { [weak self] sessionID, rect in
            guard let self, let session = self.eventLogger.store.sessions[sessionID] else { return }
            self.peek.show(session: session, at: rect, in: self.orbView)
        }

        setUpStatusItem()

        NotificationCenter.default.addObserver(
            self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    // MARK: Placement

    private func savePlacement() {
        guard let screen = OrbPlacement.screen(for: panel.frame, in: NSScreen.orbInfos) else { return }
        settings.placement = OrbPlacement.saved(frame: panel.frame, on: screen)
    }

    /// A display was added, removed or rearranged: put the orb back where it
    /// belongs, or on the menu-bar display if its own is gone.
    @objc private func screensChanged() {
        if let frame = OrbPlacement.frame(
            size: settings.size.points, saved: settings.placement, screens: NSScreen.orbInfos) {
            panel.setFrame(frame, display: true)
        }
    }

    // MARK: Status item

    private func setUpStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "circle.dotted.circle", accessibilityDescription: "Claude Orb")
            image?.isTemplate = true
            button.image = image
        }
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu
    }

    /// Rebuilt each time it opens, so checkmarks and titles are always current.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(item(panel.isVisible ? "Hide Orb" : "Show Orb", #selector(toggleVisible)))
        menu.addItem(.separator())

        let floating = item("Float Above Windows", #selector(setFloating))
        floating.state = settings.level == .floating ? .on : .off
        menu.addItem(floating)
        let desktop = item("Sit on Desktop", #selector(setDesktop))
        desktop.state = settings.level == .desktop ? .on : .off
        menu.addItem(desktop)
        menu.addItem(.separator())

        for size in OrbSize.allCases {
            let sizeItem = item(size.title, #selector(setSize(_:)))
            sizeItem.tag = size.rawValue
            sizeItem.state = settings.size == size ? .on : .off
            menu.addItem(sizeItem)
        }
        menu.addItem(.separator())

        let themes = NSMenu()
        for (index, theme) in OrbTheme.all.enumerated() {
            let themeItem = item(theme.name, #selector(setTheme(_:)))
            themeItem.tag = index
            themeItem.state = settings.theme == theme ? .on : .off
            themes.addItem(themeItem)
        }
        let themeMenu = NSMenuItem(title: "Theme", action: nil, keyEquivalent: "")
        themeMenu.submenu = themes
        menu.addItem(themeMenu)
        let fluids = NSMenu()
        for (index, model) in FluidModel.allCases.enumerated() {
            let fluidItem = item(model.title, #selector(setFluid(_:)))
            fluidItem.tag = index
            fluidItem.state = settings.fluid == model ? .on : .off
            fluids.addItem(fluidItem)
        }
        let fluidMenu = NSMenuItem(title: "Fluid", action: nil, keyEquivalent: "")
        fluidMenu.submenu = fluids
        menu.addItem(fluidMenu)
        menu.addItem(.separator())

        menu.addItem(item("Export History…", #selector(exportHistory)))
        menu.addItem(item("Import History…", #selector(importHistory)))
        menu.addItem(.separator())

        if debugMenu {
            // Beeps when no session is waiting.
            menu.addItem(item("Debug: Peek at Latest Waiting Session", #selector(debugPeek)))
            menu.addItem(.separator())
        }

        menu.addItem(item("Quit Claude Orb", #selector(quit), key: "q"))
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleVisible() {
        if panel.isVisible {
            panel.orderOut(nil)
            orbView.isPaused = true  // no point drawing a hidden orb
        } else {
            orbView.isPaused = false
            panel.orderFrontRegardless()
        }
    }

    @objc private func setFloating() { setLevel(.floating) }
    @objc private func setDesktop() { setLevel(.desktop) }

    private func setLevel(_ level: OrbLevel) {
        settings.level = level
        panel.level = level.windowLevel
    }

    @objc private func setSize(_ sender: NSMenuItem) {
        guard let size = OrbSize(rawValue: sender.tag) else { return }
        settings.size = size
        let screen = OrbPlacement.screen(for: panel.frame, in: NSScreen.orbInfos)
            ?? NSScreen.orbInfos.first
        guard let screen else { return }
        panel.setFrame(OrbPlacement.resized(panel.frame, to: size.points, on: screen), display: true)
        savePlacement()
    }

    @objc private func setTheme(_ sender: NSMenuItem) {
        guard OrbTheme.all.indices.contains(sender.tag) else { return }
        let theme = OrbTheme.all[sender.tag]
        settings.theme = theme
        orbView.theme = theme
    }

    @objc private func setFluid(_ sender: NSMenuItem) {
        guard FluidModel.allCases.indices.contains(sender.tag) else { return }
        let model = FluidModel.allCases[sender.tag]
        settings.fluid = model
        orbView.fluidModel = model
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    /// Opens the peek for the session that started waiting most recently,
    /// pointing at the orb's centre, so the peek can be tried before pins exist.
    @objc private func debugPeek() {
        guard let session = PeekLifecycle.latestWaiting(in: eventLogger.store) else {
            NSSound.beep()
            return
        }
        let centre = NSRect(x: orbView.bounds.midX - 1, y: orbView.bounds.midY - 1, width: 2, height: 2)
        peek.show(session: session, at: centre, in: orbView)
    }

    func applicationWillTerminate(_ notification: Notification) {
        eventLogger.saveHistoryNow()
    }

    // MARK: History export and import

    @objc private func exportHistory() {
        let panel = NSSavePanel()
        panel.title = "Export History"
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = Self.exportFileName(for: Date())
        panel.canCreateDirectories = true
        // An accessory app has to come forward, or the panel opens behind
        // whatever Kyle is working in.
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try eventLogger.exportHistory(to: url)
        } catch {
            showAlert("Couldn't export the history", error.localizedDescription)
        }
    }

    @objc private func importHistory() {
        let panel = NSOpenPanel()
        panel.title = "Import History"
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let summary = try eventLogger.importHistory(from: url)
            showAlert(
                "History imported",
                "\(summary.added) new sessions, \(summary.replaced) updated. "
                    + "\(summary.kept) were already newer here."
                    + (summary.skipped > 0 ? " \(summary.skipped) couldn't be read and were skipped." : ""))
        } catch HistoryError.newerVersion(let version) {
            showAlert(
                "This history is from a newer Claude Orb",
                "It uses history format \(version); this version reads up to \(OrbHistory.currentVersion). "
                    + "Update Claude Orb to import it.")
        } catch {
            showAlert("Couldn't import the history", "\(url.lastPathComponent) isn't a Claude Orb history file.")
        }
    }

    /// `ClaudeOrb-history-2026-11-14.json`, in the local calendar.
    static func exportFileName(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "ClaudeOrb-history-\(formatter.string(from: date)).json"
    }

    private func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}
