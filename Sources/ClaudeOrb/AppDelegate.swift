import AppKit
import OrbKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let settings = OrbSettings()
    private var panel: OrbPanel!
    private var orbView: OrbView!
    // Held strongly: a released status item disappears from the menu bar.
    private var statusItem: NSStatusItem!
    private let eventLogger = EventLogger()

    func applicationDidFinishLaunching(_ notification: Notification) {
        eventLogger.start()

        let size = settings.size.points
        let frame = OrbPlacement.frame(size: size, saved: settings.placement, screens: NSScreen.orbInfos)
            ?? NSRect(x: 0, y: 0, width: size, height: size)

        panel = OrbPanel(contentRect: frame)
        panel.level = settings.level.windowLevel
        guard let view = OrbView(orbFrame: NSRect(origin: .zero, size: frame.size)) else {
            let alert = NSAlert()
            alert.messageText = "Claude Orb needs Metal"
            alert.informativeText = "No Metal device was found, so the orb can't be drawn."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        orbView = view
        orbView.autoresizingMask = [.width, .height]
        orbView.onMoved = { [weak self] in self?.savePlacement() }
        panel.contentView = orbView
        panel.orderFrontRegardless()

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

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
