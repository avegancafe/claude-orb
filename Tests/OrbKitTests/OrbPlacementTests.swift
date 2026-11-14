import CoreGraphics
import Testing
@testable import OrbKit

struct OrbPlacementTests {
    // Menu-bar display first, then a second display to its left.
    let main = ScreenInfo(
        id: "main", frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
        visibleFrame: CGRect(x: 0, y: 70, width: 1512, height: 879))
    let side = ScreenInfo(
        id: "side", frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080),
        visibleFrame: CGRect(x: -1920, y: 0, width: 1920, height: 1055))

    @Test func firstLaunchIsBottomRightOfMenuBarDisplay() throws {
        let f = try #require(OrbPlacement.frame(size: 360, saved: nil, screens: [main, side]))
        #expect(f == CGRect(x: 1512 - 360 - 24, y: 70 + 24, width: 360, height: 360))
    }

    @Test func remembersPositionOnItsDisplay() throws {
        let saved = SavedPlacement(displayID: "side", offset: CGPoint(x: 100, y: 200))
        let f = try #require(OrbPlacement.frame(size: 360, saved: saved, screens: [main, side]))
        #expect(f.origin == CGPoint(x: -1820, y: 200))
    }

    @Test func fallsBackToMenuBarDisplayWhenItsDisplayIsGone() throws {
        let saved = SavedPlacement(displayID: "unplugged", offset: CGPoint(x: 100, y: 200))
        let f = try #require(OrbPlacement.frame(size: 360, saved: saved, screens: [main]))
        #expect(f == OrbPlacement.defaultFrame(size: 360, on: main))
    }

    @Test func savedRoundTrips() throws {
        let frame = CGRect(x: -1500, y: 300, width: 240, height: 240)
        let screen = try #require(OrbPlacement.screen(for: frame, in: [main, side]))
        #expect(screen.id == "side")
        let saved = OrbPlacement.saved(frame: frame, on: screen)
        #expect(OrbPlacement.frame(size: 240, saved: saved, screens: [main, side]) == frame)
    }

    @Test func keptFullyOnScreen() {
        let off = CGRect(x: 1400, y: 900, width: 360, height: 360)
        let f = OrbPlacement.clamp(off, to: main.visibleFrame)
        #expect(main.visibleFrame.contains(f))
        #expect(f.size == off.size)
    }

    @Test func resizeKeepsCentreAndStaysOnScreen() {
        let f = CGRect(x: 500, y: 400, width: 360, height: 360)
        let bigger = OrbPlacement.resized(f, to: 480, on: main)
        #expect(bigger.midX == f.midX && bigger.midY == f.midY)
        let corner = OrbPlacement.defaultFrame(size: 240, on: main)
        let grown = OrbPlacement.resized(corner, to: 480, on: main)
        #expect(main.visibleFrame.contains(grown))
    }

    @Test func hitTestCoversCoreNotCorners() {
        let size = CGSize(width: 360, height: 360)
        #expect(OrbGeometry.isOnBall(CGPoint(x: 180, y: 180), viewSize: size))
        #expect(!OrbGeometry.isOnBall(CGPoint(x: 5, y: 5), viewSize: size))
        #expect(!OrbGeometry.isOnBall(CGPoint(x: 355, y: 355), viewSize: size))
        // The disc scales with the size preset.
        #expect(OrbGeometry.hitRadius(viewSide: 480) == OrbGeometry.hitRadius(viewSide: 240) * 2)
    }
}
