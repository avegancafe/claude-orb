import CoreGraphics
import Metal
import simd
import Testing
@testable import OrbKit

/// Pins: where they project, what a click hits, and the hover ripple's ring.
struct PinTests {
    static let view = CGSize(width: 300, height: 300)

    static func mark(facing view: SIMD3<Float>, state: LiveState = .waiting, id: String = "s", spinTime: Double = 0) -> Mark {
        Mark(
            anchor: OrbRenderer.objectDirection(forView: view, time: spinTime), pull: 0.3,
            valley: 0, liveState: state, phase: 0.5, sessionID: id)
    }

    @Test func aPinFacingTheViewerProjectsToTheCentre() throws {
        let spot = try #require(OrbPins.spots(marks: [Self.mark(facing: [0, 0, 1])], spinTime: 0, viewSize: Self.view).first)
        #expect(abs(spot.centre.x - 150) < 0.5 && abs(spot.centre.y - 150) < 0.5)
        #expect(spot.sessionID == "s")
        #expect(spot.hitRadius >= CGFloat(OrbLook.pinHitRadius))
    }

    @Test func aPinOffToTheSideProjectsWhereItStands() throws {
        let mark = Self.mark(facing: [1, 0, 1])
        let spot = try #require(OrbPins.spots(marks: [mark], spinTime: 0, viewSize: Self.view).first)
        // Its head is (1 + tower + stem) object units out, at 45° from the viewer.
        let pointsPerUnit = 150 * Double(OrbGeometry.projectionScale)
        let expected = 150 + (1.3 + Double(OrbLook.pinStemLength)) * sin(.pi / 4) * pointsPerUnit
        #expect(abs(Double(spot.centre.x) - expected) < 0.5)
        #expect(abs(spot.centre.y - 150) < 0.5)
    }

    @Test func pinsOnTheFarSideAreSkipped() {
        #expect(OrbPins.spots(marks: [Self.mark(facing: [0, 0, -1])], spinTime: 0, viewSize: Self.view).isEmpty)
        // One that sticks out past the outline still counts.
        #expect(OrbPins.spots(marks: [Self.mark(facing: [1, 0, -0.1])], spinTime: 0, viewSize: Self.view).count == 1)
    }

    @Test func onlyWaitingSessionsGetPins() {
        let marks = [Self.mark(facing: [0, 0, 1], state: .working), Self.mark(facing: [0, 0, 1], state: .done)]
        #expect(OrbPins.spots(marks: marks, spinTime: 0, viewSize: Self.view).isEmpty)
    }

    @Test func clicksHitTheNearestPinInReach() {
        let near = Self.mark(facing: [0, 0, 1], id: "near")
        let behind = Self.mark(facing: [0.05, 0, -1], id: "behind")
        let centre = CGPoint(x: 150, y: 150)
        #expect(OrbPins.hit(centre, marks: [behind, near], spinTime: 0, viewSize: Self.view)?.sessionID == "near")
        #expect(OrbPins.hit(CGPoint(x: 150 + 5, y: 150), marks: [near], spinTime: 0, viewSize: Self.view) != nil)
        #expect(OrbPins.hit(CGPoint(x: 150 + 40, y: 150), marks: [near], spinTime: 0, viewSize: Self.view) == nil)
    }

    @Test func pinsStandOnTheTowerAsDrawn() throws {
        // A bouncing tower carries its pin: the drawn height wins over the pull.
        let mark = Self.mark(facing: [1, 0, 0])
        let resting = try #require(OrbPins.spots(marks: [mark], spinTime: 0, viewSize: Self.view).first)
        let stretched = try #require(
            OrbPins.spots(marks: [mark], heights: ["s": 0.5], spinTime: 0, viewSize: Self.view).first)
        let pointsPerUnit = 150 * Double(OrbGeometry.projectionScale)
        #expect(abs(Double(stretched.centre.x - resting.centre.x) - 0.2 * pointsPerUnit) < 0.5)
    }

    @Test func pinsFollowTheSpinClock() throws {
        // The same mark lands somewhere else once the orb has turned.
        let mark = Self.mark(facing: [0, 0, 1])
        let now = try #require(OrbPins.spots(marks: [mark], spinTime: 0, viewSize: Self.view).first)
        let later = try #require(OrbPins.spots(marks: [mark], spinTime: 2, viewSize: Self.view).first)
        #expect(abs(later.centre.x - now.centre.x) > 10)
        // The renderer holds the spin on that clock too.
        let held = OrbRenderer.uniforms(time: 9, aspect: 1, spinTime: 2).model
        #expect(held == OrbRenderer.modelMatrix(spinTime: 2))
    }

    @Test func thePointerMapsToTheSurfaceUnderIt() throws {
        let centre = try #require(OrbPins.surfaceDirection(at: CGPoint(x: 150, y: 150), spinTime: 3, viewSize: Self.view))
        let facing = OrbRenderer.objectDirection(forView: [0, 0, 1], time: 3)
        #expect(simd_dot(centre, facing) > 0.9999)
        #expect(OrbPins.surfaceDirection(at: CGPoint(x: 2, y: 2), spinTime: 0, viewSize: Self.view) == nil)
    }

    @Test func aHoverRingSpreadsAndEnds() {
        let ring = HoverRing(origin: [0, 0, 1], startTime: 10)
        let early = ring.shaderData(at: 10.2), late = ring.shaderData(at: 11)
        #expect(late[0].w > early[0].w)
        #expect(late[1].x < OrbLook.hoverRingAmplitude)
        #expect(!ring.isOver(at: 11))
        #expect(ring.isOver(at: 10 + OrbLook.hoverRingLifetime))
    }
}

/// Pins and the hover ripple on the real render.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct PinRenderTests {
    typealias Pixel = OffscreenRenderTests.Pixel

    /// Anthropic red, not the orb's orange: red well over twice green.
    static func isPinRed(_ p: Pixel) -> Bool {
        p.a > 0 && p.r >= 100 && Double(p.r) > 2.5 * Double(p.g) && Double(p.r) > 2.5 * Double(p.b)
    }

    static func redPixels(_ pixel: (Int, Int) -> Pixel, size: Int, near centre: (Int, Int)? = nil, radius: Int = 0) -> Int {
        var count = 0
        for y in 0..<size {
            for x in 0..<size {
                if let centre, abs(x - centre.0) > radius || abs(y - centre.1) > radius { continue }
                if isPinRed(pixel(x, y)) { count += 1 }
            }
        }
        return count
    }

    @Test func aWaitingSessionGetsARedPinAtItsAnchor() throws {
        let time = 2.0
        let anchor = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time)
        let waiting = Mark(anchor: anchor, pull: 0.3, valley: 0.05, liveState: .waiting, phase: 0.5)
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, marks: [waiting])
        #expect(Self.redPixels(pixel, size: size, near: (size / 2, size / 2), radius: 8) > 8)
    }

    @Test(arguments: [LiveState.done, .working])
    func otherSessionsGetNoRedAtAll(state: LiveState) throws {
        let time = 2.0
        let anchor = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time)
        let mark = Mark(anchor: anchor, pull: 0.3, valley: 0.05, liveState: state, phase: 0.5)
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, marks: [mark])
        #expect(Self.redPixels(pixel, size: size) == 0)
    }

    @Test func theHoverRippleMovesTheBareSurfaceButNotAMark() throws {
        let time = 2.0
        let centre = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time)
        // Young enough that the ring is still well inside a valley's width.
        let ring = HoverRing(origin: centre, startTime: time - 0.14)
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        let size = 128

        func image(_ rings: [HoverRing], _ marks: [Mark]) throws -> [UInt8] {
            renderer.hoverRings = rings
            renderer.marks = marks
            let texture = try renderer.renderOffscreen(width: size, height: size, time: time)
            var bytes = [UInt8](repeating: 0, count: size * size * 4)
            texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
            return bytes
        }
        /// Pixels that differ within 6 px of the centre: the ring, and well
        /// inside a valley there (about 0.24 rad at this size).
        func difference(_ a: [UInt8], _ b: [UInt8]) -> Int {
            var count = 0
            for y in (size / 2 - 6)...(size / 2 + 6) {
                for x in (size / 2 - 6)...(size / 2 + 6) {
                    let dx = x - size / 2, dy = y - size / 2
                    guard dx * dx + dy * dy <= 36 else { continue }
                    let i = (y * size + x) * 4
                    if a[i..<(i + 4)] != b[i..<(i + 4)] { count += 1 }
                }
            }
            return count
        }

        let bare = try difference(image([], []), image([ring], []))
        #expect(bare > 20, "the hover ring barely changed the bare surface: \(bare)")

        // A mark right under the ring keeps it out of its valley entirely.
        let mark = Mark(anchor: centre, pull: 0.3, valley: 0.05, liveState: .done, phase: 0)
        let marked = try difference(image([], [mark]), image([ring], [mark]))
        #expect(marked == 0, "the hover ring moved a mark: \(marked) pixels")
    }
}
