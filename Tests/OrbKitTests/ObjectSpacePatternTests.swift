import Foundation
import Metal
import simd
import Testing
@testable import OrbKit

/// Jelly's sugar glints and Sea urchin's halftone are printed on the orb
/// itself: they turn with it, while the light that sets their tone stays put.
///
/// Each test renders the same moment (time and wall time held) at two spins.
/// A bare sphere lit from a fixed light looks the same at any spin, so with
/// patterns locked to the screen both frames would match pixel for pixel.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct ObjectSpacePatternTests {
    typealias Image = (pixel: (Int, Int) -> OffscreenRenderTests.Pixel, size: Int)

    static let size = 512
    static let time = 3.0

    /// The spin after `time` that turns the orb `degrees` further.
    static func spin(_ theme: OrbTheme, degrees: Float) -> Double {
        time + Double(degrees * .pi / 180 / theme.motion.rotationSpeed)
    }

    static func frames(_ theme: OrbTheme, degrees: Float = 12) throws -> (a: Image, b: Image) {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme)
        let a = try OffscreenRenderTests.pixels(
            renderer: renderer, size: size, time: time, wallTime: time, spinTime: time)
        let b = try OffscreenRenderTests.pixels(
            renderer: renderer, size: size, time: time, wallTime: time, spinTime: spin(theme, degrees: degrees))
        return (a, b)
    }

    static func luma(_ p: OffscreenRenderTests.Pixel) -> Float {
        0.299 * Float(p.r) + 0.587 * Float(p.g) + 0.114 * Float(p.b)
    }

    /// Luma at a sub-pixel position, bilinearly.
    static func sample(_ image: Image, _ x: Float, _ y: Float) -> Float {
        let fx = x - 0.5, fy = y - 0.5
        let x0 = Int(fx.rounded(.down)), y0 = Int(fy.rounded(.down))
        let tx = fx - Float(x0), ty = fy - Float(y0)
        func at(_ x: Int, _ y: Int) -> Float {
            luma(image.pixel(min(max(x, 0), image.size - 1), min(max(y, 0), image.size - 1)))
        }
        let top = at(x0, y0) * (1 - tx) + at(x0 + 1, y0) * tx
        let bottom = at(x0, y0 + 1) * (1 - tx) + at(x0 + 1, y0 + 1) * tx
        return top * (1 - ty) + bottom * ty
    }

    /// Where object-space point `p` lands on screen (pixels, top-left
    /// origin) at `spinTime`, and whether it faces the viewer.
    static func project(_ p: SIMD3<Float>, spinTime: Double, theme: OrbTheme) -> (SIMD2<Float>, facing: Float) {
        let u = OrbRenderer.uniforms(time: time, aspect: 1, spinTime: spinTime, theme: theme)
        let view = u.model * SIMD4<Float>(p, 1)
        let clip = u.projection * view
        let s = Float(size)
        return ([(clip.x + 1) / 2 * s, (1 - clip.y) / 2 * s], view.z)
    }

    /// The object-space points on the unit sphere under a grid of pixels
    /// round the middle of frame A (well inside the silhouette).
    static func trackedPoints(_ theme: OrbTheme) -> [SIMD3<Float>] {
        let u = OrbRenderer.uniforms(time: time, aspect: 1, spinTime: time, theme: theme)
        let scale = u.projection.columns.1.y  // NDC per object unit
        var points: [SIMD3<Float>] = []
        for py in stride(from: size / 4, to: 3 * size / 4, by: 3) {
            for px in stride(from: size / 4, to: 3 * size / 4, by: 3) {
                let x = (2 * (Float(px) + 0.5) / Float(size) - 1) / scale
                let y = (1 - 2 * (Float(py) + 0.5) / Float(size)) / scale
                let rr = x * x + y * y
                guard rr < 0.6 * 0.6 else { continue }
                let view = SIMD4<Float>(x, y, sqrt(1 - rr), 0)
                let object = u.model.transpose * view
                points.append([object.x, object.y, object.z])
            }
        }
        return points
    }

    /// Mean luma difference between frame A and frame B, at the same object
    /// points (tracked) and at the same screen pixels (fixed).
    static func errors(_ theme: OrbTheme, _ frames: (a: Image, b: Image)) -> (tracked: Float, fixed: Float, count: Int) {
        let spinB = spin(theme, degrees: 12)
        var tracked: Float = 0, fixed: Float = 0, count = 0
        for p in trackedPoints(theme) {
            let (sa, _) = project(p, spinTime: time, theme: theme)
            let (sb, facing) = project(p, spinTime: spinB, theme: theme)
            guard facing > 0.5 else { continue }
            let va = sample(frames.a, sa.x, sa.y)
            tracked += abs(va - sample(frames.b, sb.x, sb.y))
            fixed += abs(va - sample(frames.b, sa.x, sa.y))
            count += 1
        }
        return (tracked / Float(max(count, 1)), fixed / Float(max(count, 1)), count)
    }

    /// Mean luma difference over the middle of the two frames, pixel for pixel.
    static func middleDifference(_ frames: (a: Image, b: Image)) -> Float {
        var sum: Float = 0, n = 0
        for y in (3 * size / 8)..<(5 * size / 8) {
            for x in (3 * size / 8)..<(5 * size / 8) {
                sum += abs(luma(frames.a.pixel(x, y)) - luma(frames.b.pixel(x, y)))
                n += 1
            }
        }
        return sum / Float(n)
    }

    // MARK: Test themes: lit flat, so the printed pattern is all that varies.

    /// Jelly in one flat band with no sticker or glow, and plenty of big glints.
    static var flatJelly: OrbTheme {
        var theme = OrbTheme.jelly
        guard case .jelly(var j) = theme.shading else { fatalError("Jelly isn't jelly-shaded") }
        j.bandTones = [1, 1, 1, 1]
        j.glowLift = 0
        j.stickerLift = 0
        j.sparkleDensity = 0.5
        j.sparkleCell = 0.06
        j.sparkleLift = 1
        theme.shading = .jelly(j)
        return theme
    }

    /// Sea urchin under an even half light: a checker of dots everywhere,
    /// with no caustics, highlight, haze or key line.
    static var flatUrchin: OrbTheme {
        var theme = OrbTheme.urchin
        guard case .urchin(var r) = theme.shading else { fatalError("Sea urchin isn't urchin-shaded") }
        theme.ambient = 1
        r.lightLevel = 0.5
        r.inkGamma = 1
        r.causticStrength = 0
        r.specularStrength = 0
        r.fog = 0
        r.depthDarkening = 0
        r.keyLine = 0.001
        r.grain = 0
        r.paperGrain = 0
        theme.shading = .urchin(r)
        return theme
    }

    // MARK: Tests

    @Test(arguments: [OrbTheme.jelly, OrbTheme.urchin])
    func patternChangesUnderAFixedPixelAsTheOrbTurns(theme: OrbTheme) throws {
        // Jelly's glints are sparse, so the change is small, but locked to
        // the screen it's nothing at all (under 0.03).
        let diff = Self.middleDifference(try Self.frames(theme))
        #expect(diff > 0.2, "\(theme.name): the middle of the orb looks the same after a 12° turn (Δ \(diff))")
    }

    @Test(arguments: [ObjectSpacePatternTests.flatJelly, ObjectSpacePatternTests.flatUrchin])
    func patternFollowsTheSurface(theme: OrbTheme) throws {
        let (tracked, fixed, count) = Self.errors(theme, try Self.frames(theme))
        #expect(count > 500, "too few points stayed in view: \(count)")
        #expect(fixed > 4, "\(theme.name): the pattern should change under a fixed pixel (Δ \(fixed))")
        #expect(tracked < 0.4 * fixed,
                "\(theme.name): the pattern should ride the surface; tracked Δ \(tracked), fixed Δ \(fixed)")
    }
}
