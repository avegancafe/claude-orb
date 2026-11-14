import CoreGraphics

/// A display, reduced to what placement needs. Coordinates are AppKit screen
/// coordinates (origin bottom-left of the menu-bar display).
public struct ScreenInfo: Equatable, Sendable {
    /// Stable identifier for the display (its UUID string).
    public var id: String
    public var frame: CGRect
    /// The frame minus the menu bar and Dock.
    public var visibleFrame: CGRect

    public init(id: String, frame: CGRect, visibleFrame: CGRect) {
        self.id = id
        self.frame = frame
        self.visibleFrame = visibleFrame
    }
}

/// Where the orb was last left: which display, and where on it.
public struct SavedPlacement: Codable, Equatable, Sendable {
    public var displayID: String
    /// Window origin relative to that display's frame origin, so the spot
    /// survives the display being rearranged.
    public var offset: CGPoint

    public init(displayID: String, offset: CGPoint) {
        self.displayID = displayID
        self.offset = offset
    }
}

/// Window placement rules from "How does the window behave?": one orb,
/// bottom-right of the menu-bar display on first launch, then wherever it was
/// left, always fully on screen.
public enum OrbPlacement {
    /// Gap between the orb's window and the screen edges on first launch.
    public static let margin: CGFloat = 24

    /// First-launch spot: bottom-right of the screen's visible area.
    public static func defaultFrame(size: CGFloat, on screen: ScreenInfo) -> CGRect {
        let v = screen.visibleFrame
        let frame = CGRect(x: v.maxX - size - margin, y: v.minY + margin, width: size, height: size)
        return clamp(frame, to: v)
    }

    /// Moves `frame` the least distance needed to sit fully inside `bounds`.
    public static func clamp(_ frame: CGRect, to bounds: CGRect) -> CGRect {
        var f = frame
        if f.maxX > bounds.maxX { f.origin.x = bounds.maxX - f.width }
        if f.minX < bounds.minX { f.origin.x = bounds.minX }
        if f.maxY > bounds.maxY { f.origin.y = bounds.maxY - f.height }
        if f.minY < bounds.minY { f.origin.y = bounds.minY }
        return f
    }

    /// Where the orb goes at launch or when displays change.
    /// - Parameter screens: all displays, the menu-bar display first (as
    ///   `NSScreen.screens` orders them).
    /// - Returns: `nil` only when there are no screens at all.
    public static func frame(size: CGFloat, saved: SavedPlacement?, screens: [ScreenInfo]) -> CGRect? {
        guard let menuBarScreen = screens.first else { return nil }
        guard let saved, let screen = screens.first(where: { $0.id == saved.displayID }) else {
            return defaultFrame(size: size, on: menuBarScreen)
        }
        let origin = CGPoint(x: screen.frame.minX + saved.offset.x, y: screen.frame.minY + saved.offset.y)
        return clamp(CGRect(origin: origin, size: CGSize(width: size, height: size)), to: screen.visibleFrame)
    }

    /// The screen a frame mostly sits on, for saving and clamping.
    public static func screen(for frame: CGRect, in screens: [ScreenInfo]) -> ScreenInfo? {
        let overlaps = screens.map { screen -> (ScreenInfo, CGFloat) in
            let i = screen.frame.intersection(frame)
            return (screen, i.isNull ? 0 : i.width * i.height)
        }
        guard let best = overlaps.max(by: { $0.1 < $1.1 }), best.1 > 0 else {
            // Off every screen: fall back to the one whose centre is nearest.
            return screens.min { distance($0.frame, frame) < distance($1.frame, frame) }
        }
        return best.0
    }

    /// The record to save for a frame on a screen.
    public static func saved(frame: CGRect, on screen: ScreenInfo) -> SavedPlacement {
        SavedPlacement(
            displayID: screen.id,
            offset: CGPoint(x: frame.minX - screen.frame.minX, y: frame.minY - screen.frame.minY))
    }

    /// A frame resized to `size` around the same centre, kept on `screen`.
    public static func resized(_ frame: CGRect, to size: CGFloat, on screen: ScreenInfo) -> CGRect {
        let f = CGRect(x: frame.midX - size / 2, y: frame.midY - size / 2, width: size, height: size)
        return clamp(f, to: screen.visibleFrame)
    }

    private static func distance(_ a: CGRect, _ b: CGRect) -> CGFloat {
        hypot(a.midX - b.midX, a.midY - b.midY)
    }
}
