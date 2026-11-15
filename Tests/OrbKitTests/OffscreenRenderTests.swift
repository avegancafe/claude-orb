import Metal
import Testing
@testable import OrbKit

/// Renders one frame of the real orb pipeline offscreen and checks the pixels:
/// transparent corners, an opaque orange middle.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct OffscreenRenderTests {
    struct Pixel { var r, g, b, a: UInt8 }

    static func render(size: Int, time: Double, marks: [Mark] = []) throws -> (pixel: (Int, Int) -> Pixel, size: Int) {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        renderer.marks = marks
        let texture = try renderer.renderOffscreen(width: size, height: size, time: time)
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        return ({ x, y in
            let i = (y * size + x) * 4
            return Pixel(r: bytes[i + 2], g: bytes[i + 1], b: bytes[i], a: bytes[i + 3])  // BGRA
        }, size)
    }

    /// Hue in degrees, 0...360.
    static func hue(_ p: Pixel) -> Double {
        let r = Double(p.r) / 255, g = Double(p.g) / 255, b = Double(p.b) / 255
        let maxC = max(r, g, b), minC = min(r, g, b), d = maxC - minC
        guard d > 0 else { return 0 }
        var h: Double
        if maxC == r { h = (g - b) / d } else if maxC == g { h = (b - r) / d + 2 } else { h = (r - g) / d + 4 }
        h *= 60
        return h < 0 ? h + 360 : h
    }

    @Test(arguments: [0.0, 7.3])
    func cornersAreTransparentAndCentreIsOpaqueOrange(time: Double) throws {
        let (pixel, size) = try Self.render(size: 256, time: time)
        let last = size - 1

        for (x, y) in [(0, 0), (last, 0), (0, last), (last, last)] {
            #expect(pixel(x, y).a == 0, "corner (\(x), \(y)) should be transparent")
        }

        let centre = pixel(size / 2, size / 2)
        #expect(centre.a == 255, "centre should be opaque, got alpha \(centre.a)")
        #expect(centre.r > centre.g && centre.g > centre.b, "centre should be orange, got \(centre)")
        let h = Self.hue(centre)
        #expect((15...45).contains(h), "centre hue \(h)° should be orange")
    }

    /// Spread over the hour before the warble's clock wraps, so rare
    /// alignments of swells, crests and blobs get a chance to show up.
    static let sampleTimes: [Double] = [0, 3, 7.3] + (0..<29).map { Double($0) * 123.7 + 41.3 }

    @Test(arguments: sampleTimes)
    func spikeTipsStayInsideTheView(time: Double) throws {
        // Everything outside the `viewFill` circle must stay transparent, or
        // `OrbGeometry.maxRadius` is too small and tips get clipped at the
        // window edge.
        let (pixel, size) = try Self.render(size: 256, time: time)
        let c = Double(size) / 2
        let limit = c * Double(OrbGeometry.viewFill) + 1.5
        var outside = 0
        for y in 0..<size {
            for x in 0..<size {
                let dx = Double(x) + 0.5 - c, dy = Double(y) + 0.5 - c
                if (dx * dx + dy * dy).squareRoot() > limit && pixel(x, y).a != 0 { outside += 1 }
            }
        }
        #expect(outside == 0, "\(outside) pixels drawn outside the view-fill circle at t=\(time)")
    }

    @Test(arguments: sampleTimes)
    func orbFillsAboutTheExpectedDisc(time: Double) throws {
        // A point just inside the clickable disc is always on the ball, so the
        // hit-test never lets a click through the solid core.
        let (pixel, size) = try Self.render(size: 256, time: time)
        let r = OrbGeometry.hitRadius(viewSide: CGFloat(size)) * 0.9
        let c = Double(size) / 2
        for k in 0..<16 {
            let angle = Double(k) * .pi / 8
            let x = Int(c + Double(r) * cos(angle)), y = Int(c + Double(r) * sin(angle))
            #expect(pixel(x, y).a == 255, "(\(x), \(y)) should be on the ball at t=\(time)")
        }
    }
}
