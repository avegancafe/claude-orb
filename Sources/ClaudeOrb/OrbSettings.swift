import AppKit
import OrbKit

/// The orb's window level: above every window, or down on the desktop.
enum OrbLevel: String {
    case floating
    case desktop

    var windowLevel: NSWindow.Level {
        switch self {
        case .floating:
            return .floating
        case .desktop:
            // Just above Finder's desktop icons, so the orb still gets clicks
            // but every normal window covers it.
            return NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        }
    }
}

/// Size presets from "How does the window behave?", in points.
enum OrbSize: Int, CaseIterable {
    case small = 240
    case medium = 360
    case large = 480
    case extraLarge = 960

    static let `default` = OrbSize.medium

    var points: CGFloat { CGFloat(rawValue) }

    var title: String {
        switch self {
        case .small: return "Small (240pt)"
        case .medium: return "Medium (360pt)"
        case .large: return "Large (480pt)"
        case .extraLarge: return "Extra large (960pt)"
        }
    }
}

/// What the orb remembers between launches, kept in UserDefaults.
struct OrbSettings {
    private let defaults: UserDefaults
    private enum Key {
        static let level = "orb.level"
        static let size = "orb.size"
        static let placement = "orb.placement"
        static let theme = "orb.theme"
        static let fluid = "orb.fluid"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var level: OrbLevel {
        get { defaults.string(forKey: Key.level).flatMap(OrbLevel.init) ?? .floating }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.level) }
    }

    var size: OrbSize {
        get { OrbSize(rawValue: defaults.integer(forKey: Key.size)) ?? .default }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.size) }
    }

    var theme: OrbTheme {
        get { defaults.string(forKey: Key.theme).flatMap(OrbTheme.named) ?? .default }
        nonmutating set { defaults.set(newValue.id, forKey: Key.theme) }
    }

    /// Which model moves the fluid. The droplet by default while it's being
    /// tried out; the wave grid is one click away in the menu.
    var fluid: FluidModel {
        get { FluidModel(stored: defaults.string(forKey: Key.fluid)) }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Key.fluid) }
    }

    var placement: SavedPlacement? {
        get {
            defaults.data(forKey: Key.placement).flatMap { try? JSONDecoder().decode(SavedPlacement.self, from: $0) }
        }
        nonmutating set {
            defaults.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Key.placement)
        }
    }
}

extension NSScreen {
    /// A stable identifier for this display: its UUID, which survives
    /// reconnects and reboots (unlike the display number on its own).
    var orbDisplayID: String {
        let number = (deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
        if let uuid = CGDisplayCreateUUIDFromDisplayID(number)?.takeRetainedValue(),
           let string = CFUUIDCreateString(nil, uuid) as String? {
            return string
        }
        return "display-\(number)"
    }

    var orbInfo: ScreenInfo {
        ScreenInfo(id: orbDisplayID, frame: frame, visibleFrame: visibleFrame)
    }

    /// All displays, the menu-bar display first.
    static var orbInfos: [ScreenInfo] { screens.map(\.orbInfo) }
}
