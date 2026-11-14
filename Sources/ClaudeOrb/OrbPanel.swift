import AppKit

/// The orb's window: borderless, transparent, shadowless, on every Space and
/// over full-screen apps.
///
/// A non-activating panel, so clicking or dragging the orb never takes focus
/// away from whatever app Kyle is typing in.
final class OrbPanel: NSPanel {
    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        // Panels hide when their app deactivates by default, and an accessory
        // app is almost never active, so the orb would vanish.
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        // Moving is done by OrbView, so a drag that leaves the ball's disc
        // doesn't fall back to AppKit's own window dragging.
        isMovable = false
        acceptsMouseMovedEvents = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}
