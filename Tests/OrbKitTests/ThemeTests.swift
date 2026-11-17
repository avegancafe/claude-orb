import Foundation
import Metal
import Testing
@testable import OrbKit

/// Every theme on the real render: its body is its one colour.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct ThemeTests {
    typealias Pixel = OffscreenRenderTests.Pixel

    @Test func themesHaveUniqueIDsAndAreFoundByThem() {
        let ids = OrbTheme.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for theme in OrbTheme.all { #expect(OrbTheme.named(theme.id) == theme) }
    }

    @Test(arguments: OrbTheme.all, [0.0, 7.3])
    func theBodyIsTheThemesOneHue(theme: OrbTheme, time: Double) throws {
        // Most coloured pixels (not near-grey highlights) sit near the theme
        // colour's hue: lighting changes brightness, not hue.
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, theme: theme)
        if Self.isAchromatic(theme) {
            // A neutral body (glossy black) has no hue to keep: it stays
            // neutral, its reflections adding no second colour.
            var opaque = 0, coloured = 0
            for y in 0..<size {
                for x in 0..<size where pixel(x, y).a == 255 {
                    opaque += 1
                    if Self.chroma(pixel(x, y)) > 0.04 { coloured += 1 }
                }
            }
            #expect(opaque > 1000)
            #expect(Double(coloured) / Double(opaque) < 0.02, "\(theme.name): \(coloured) of \(opaque) pixels are tinted")
            return
        }
        let want = OffscreenRenderTests.hue(OffscreenRenderTests.pixel(theme.color))
        var near = 0, coloured = 0
        for y in 0..<size {
            for x in 0..<size {
                // A see-through body: its premultiplied pixels keep their
                // hue, but faint ones round it off.
                let p = pixel(x, y)
                guard theme.isTranslucent ? p.a > 64 : p.a == 255, Self.chroma(p) > 0.04 else { continue }
                coloured += 1
                if OffscreenRenderTests.hueDistance(OffscreenRenderTests.hue(p), want) <= 20 { near += 1 }
            }
        }
        #expect(coloured > 1000)
        #expect(Double(near) / Double(coloured) > 0.95, "\(theme.name): only \(near) of \(coloured) near \(want)°")
    }

    /// Whether a theme's one colour is a neutral (black, grey), with no hue.
    static func isAchromatic(_ theme: OrbTheme) -> Bool {
        chroma(OffscreenRenderTests.pixel(theme.color)) < 0.02
    }

    // MARK: Ferrofluid

    @Test(arguments: [0.0, 7.3])
    func ferrofluidIsGlossyBlack(time: Double) throws {
        // Like the real thing: mostly black, with bright reflections of the
        // studio and the light on it. A flat black disc would fail the second.
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, theme: .ferrofluid)
        var opaque = 0, dark = 0, bright = 0
        for y in 0..<size {
            for x in 0..<size where pixel(x, y).a == 255 {
                opaque += 1
                let l = Self.luma(pixel(x, y))
                if l < 0.15 { dark += 1 }
                if l > 0.7 { bright += 1 }
            }
        }
        #expect(opaque > 1000)
        #expect(Double(dark) / Double(opaque) > 0.6, "only \(dark) of \(opaque) pixels are dark")
        #expect(bright > 20, "only \(bright) bright reflection pixels")
    }

    @Test(arguments: [0.0, 7.3])
    func ferrofluidSilhouetteHasAWhiteOutline(time: Double) throws {
        // Coming in from the left edge, the first few pixels on the orb are
        // the white outline, so the black shape reads against a dark desktop.
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, theme: .ferrofluid)
        var rows = 0, outlined = 0
        for y in stride(from: 0, to: size, by: 2) {
            guard let x = (0..<size).first(where: { pixel($0, y).a == 255 }) else { continue }
            rows += 1
            let edge = (x..<min(x + 3, size)).map { Self.luma(pixel($0, y)) }.max() ?? 0
            if edge > 0.8 { outlined += 1 }
        }
        #expect(rows > 40)
        #expect(Double(outlined) / Double(rows) > 0.9, "only \(outlined) of \(rows) rows start with the white outline")
    }

    static func chroma(_ p: Pixel) -> Double {
        Double(max(p.r, p.g, p.b) - min(p.r, p.g, p.b)) / 255
    }

    static func luma(_ p: Pixel) -> Double {
        (0.2126 * Double(p.r) + 0.7152 * Double(p.g) + 0.0722 * Double(p.b)) / 255
    }

    // MARK: J2 Navy

    @Test func navyIsJ2BrandNavy() {
        let c = OrbTheme.navy.color * Float(255)
        #expect(c.x.rounded() == 0x29 && c.y.rounded() == 0x2D && c.z.rounded() == 0x4E)
        // Its fluid moves like Ferrofluid's; only its raindrops and clicks are tuned.
        var navy = OrbTheme.navy.motion
        let ferrofluid = OrbTheme.ferrofluid.motion
        navy.raindropInterval = ferrofluid.raindropInterval
        navy.raindropStrength = ferrofluid.raindropStrength
        navy.clickStrength = ferrofluid.clickStrength
        #expect(navy == ferrofluid, "Navy moves like Ferrofluid")
    }

    @Test(arguments: [0.0, 7.3])
    func navysRimLightsTheSilhouette(time: Double) throws {
        // The rim brightens pixels at the silhouette (the opaque pixels next
        // to transparent ones) far more than the body as a whole, so a dark
        // body still stands out on a dark wallpaper.
        var unlit = OrbTheme.navy
        guard case .smooth(var smooth) = unlit.shading else { Issue.record("Navy isn't smooth"); return }
        smooth.rimStrength = 0
        unlit.shading = .smooth(smooth)
        let (rimmed, size) = try OffscreenRenderTests.render(size: 256, time: time, theme: .navy)
        let (plain, _) = try OffscreenRenderTests.render(size: 256, time: time, theme: unlit)
        var edgeGain = 0.0, edges = 0, allGain = 0.0, all = 0
        for y in 1..<(size - 1) {
            for x in 1..<(size - 1) where rimmed(x, y).a == 255 {
                let gain = Self.luma(rimmed(x, y)) - Self.luma(plain(x, y))
                allGain += gain
                all += 1
                let isEdge = [(-1, 0), (1, 0), (0, -1), (0, 1)].contains { rimmed(x + $0.0, y + $0.1).a == 0 }
                guard isEdge else { continue }
                edgeGain += gain
                edges += 1
            }
        }
        let middleGain = allGain / Double(all)
        #expect(edges > 100)
        #expect(edgeGain / Double(edges) > 0.08, "rim adds only \(edgeGain / Double(edges)) at the edge")
        #expect(edgeGain / Double(edges) > 2 * middleGain, "rim should light the edge more than the body as a whole (\(middleGain))")
    }

    // MARK: Jelly and Sea urchin

    /// One frame at a fixed pose (animation and spin clocks held), with the
    /// wall clock, which only the stylized shimmer reads, at `wall`.
    static func frame(_ theme: OrbTheme, wall: Double, size: Int = 256) throws -> [UInt8] {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme)
        return OffscreenRenderTests.flatten(
            try OffscreenRenderTests.pixels(renderer: renderer, size: size, time: 2, wallTime: wall, spinTime: 2))
    }

    @Test(arguments: [OrbTheme.jelly, .urchin])
    func theShimmerMovesWithTheShapeHeldStill(theme: OrbTheme) throws {
        // Jelly's drifting chunks and shimmering caustic, and Sea urchin's
        // caustics, change pixels over time even with the surface and spin
        // frozen.
        let a = try Self.frame(theme, wall: 100, size: 512), b = try Self.frame(theme, wall: 101.3, size: 512)
        let changed = zip(a, b).filter { $0 != $1 }.count
        #expect(changed > 200, "\(theme.name): only \(changed) bytes changed")
    }

    @Test(arguments: [OrbTheme.ferrofluid, .navy])
    func otherThemesIgnoreTheShimmerClock(theme: OrbTheme) throws {
        // The control for the test above: with no marks, the wall clock alone
        // moves nothing in a theme without a shimmer.
        #expect(try Self.frame(theme, wall: 100) == Self.frame(theme, wall: 101.3))
    }

    @Test(arguments: [0.0, 7.3])
    func urchinIsPrintedInInkAndPaper(time: Double) throws {
        // Halftone: the body is mostly the solid ink or the paper (the ink
        // lifted towards white), with plenty of both.
        guard case .urchin(let urchin) = OrbTheme.urchin.shading else { Issue.record("not an urchin"); return }
        let ink = OffscreenRenderTests.pixel(OrbTheme.urchin.color)
        let paper = OffscreenRenderTests.pixel(OrbTheme.urchin.color + (1 - OrbTheme.urchin.color) * urchin.paperLift)
        let (pixel, size) = try OffscreenRenderTests.render(size: 512, time: time, theme: .urchin)
        var inks = 0, papers = 0, body = 0
        func near(_ p: Pixel, _ q: Pixel) -> Bool {
            abs(Int(p.r) - Int(q.r)) + abs(Int(p.g) - Int(q.g)) + abs(Int(p.b) - Int(q.b)) <= 12
        }
        for y in 0..<size {
            for x in 0..<size where pixel(x, y).a == 255 {
                body += 1
                if near(pixel(x, y), ink) { inks += 1 } else if near(pixel(x, y), paper) { papers += 1 }
            }
        }
        let inkShare = Double(inks) / Double(body), paperShare = Double(papers) / Double(body)
        #expect(inkShare > 0.15 && paperShare > 0.15, "ink \(inkShare), paper \(paperShare)")
        #expect(inkShare + paperShare > 0.6, "the dots' edges should be crisp: ink \(inkShare), paper \(paperShare)")
    }

    @Test(arguments: [OrbTheme.jelly, .urchin])
    func switchingThemesSwapsThePhysicsToo(theme: OrbTheme) throws {
        // A renderer switched to the theme mid-run steps its fluid with the
        // theme's physics from then on, as a fresh one does.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let anchor = OrbRenderer.objectDirection(
            forView: [0.3, 0.2, 0.93], time: 3, rotationSpeed: theme.motion.rotationSpeed)
        let working = [Mark(anchor: anchor, pull: 0.4, valley: 0.05, liveState: .working, phase: 1, sessionID: "w")]
        func run(_ renderer: OrbRenderer, switchTo: OrbTheme?) throws -> [UInt8] {
            renderer.marks = working
            _ = try OffscreenRenderTests.pixels(renderer: renderer, size: 64, time: 0)
            if let switchTo { renderer.theme = switchTo }
            return OffscreenRenderTests.flatten(try OffscreenRenderTests.pixels(renderer: renderer, size: 128, time: 3))
        }
        let switched = try run(OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm), switchTo: theme)
        let fresh = try run(OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme), switchTo: nil)
        #expect(switched == fresh)
    }
}
