import AppKit

// A menu bar app: no Dock icon, no app-switcher entry. The orb's window and the
// status item are its only UI.
let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
