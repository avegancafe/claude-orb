import Foundation
import Metal
import Testing
@testable import OrbKit

/// Every theme on the real render: its body is its one colour, and a waiting
/// session's pin stays Anthropic red whatever the theme.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct ThemeTests {
    typealias Pixel = OffscreenRenderTests.Pixel

    @Test func themesHaveUniqueIDsAndAreFoundByThem() {
        let ids = OrbTheme.all.map(\.id)
        #expect(Set(ids).count == ids.count)
        for theme in OrbTheme.all { #expect(OrbTheme.named(theme.id) == theme) }
    }

    @Test(arguments: OrbTheme.all)
    func thePinStaysRedInEveryTheme(theme: OrbTheme) throws {
        let time = 2.0
        let anchor = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time)
        let waiting = Mark(anchor: anchor, pull: 0.3, valley: 0.05, liveState: .waiting, phase: 0.5)
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, marks: [waiting], theme: theme)
        let red = PinRenderTests.redPixels(pixel, size: size, near: (size / 2, size / 2), radius: 8)
        #expect(red > 8, "\(theme.name): only \(red) pin-red pixels at the anchor")
    }

    @Test(arguments: OrbTheme.all, [0.0, 7.3])
    func theBodyIsTheThemesOneHue(theme: OrbTheme, time: Double) throws {
        // Most coloured pixels (not near-grey highlights) sit near the theme
        // colour's hue: lighting changes brightness, not hue.
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, theme: theme)
        let want = OffscreenRenderTests.hue(OffscreenRenderTests.pixel(theme.color))
        var near = 0, coloured = 0
        for y in 0..<size {
            for x in 0..<size {
                let p = pixel(x, y)
                guard p.a == 255, Self.chroma(p) > 0.04 else { continue }
                coloured += 1
                if OffscreenRenderTests.hueDistance(OffscreenRenderTests.hue(p), want) <= 20 { near += 1 }
            }
        }
        #expect(coloured > 1000)
        #expect(Double(near) / Double(coloured) > 0.95, "\(theme.name): only \(near) of \(coloured) near \(want)°")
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
        #expect(OrbTheme.navy.motion == OrbTheme.ferrofluid.motion, "Navy moves like Ferrofluid")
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
}
