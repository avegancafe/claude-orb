import Foundation
import Metal
import Testing
@testable import OrbKit

/// Renders one frame of the real orb pipeline offscreen and checks the pixels:
/// transparent corners, an opaque orange middle, flat cel tones, an ink
/// outline, and poses that hold for a whole animation step.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct OffscreenRenderTests {
    struct Pixel { var r, g, b, a: UInt8 }

    static func render(
        size: Int, time: Double, marks: [Mark] = [], theme: OrbTheme = .default
    ) throws -> (pixel: (Int, Int) -> Pixel, size: Int) {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme)
        renderer.marks = marks
        return try pixels(renderer: renderer, size: size, time: time)
    }

    static func pixels(
        renderer: OrbRenderer, size: Int, time: Double, wallTime: Double? = nil, spinTime: Double? = nil
    ) throws -> (pixel: (Int, Int) -> Pixel, size: Int) {
        let texture = try renderer.renderOffscreen(
            width: size, height: size, time: time, wallTime: wallTime, spinTime: spinTime)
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

    static var cel: OrbTheme.Cel {
        guard case .cel(let cel) = OrbTheme.cel.shading else { fatalError("Cel isn't cel-shaded") }
        return cel
    }

    /// The Cel theme's colour times `tone`, or lifted `lift` of the way to white, in 8-bit.
    static func tone(_ tone: Float, lift: Float = 0) -> SIMD3<Float> {
        let c = OrbTheme.cel.color * tone
        return (c + (SIMD3<Float>(repeating: 1) - c) * lift) * 255
    }

    static func matches(_ p: Pixel, _ t: SIMD3<Float>, tolerance: Float = 2.5) -> Bool {
        abs(Float(p.r) - t.x) <= tolerance && abs(Float(p.g) - t.y) <= tolerance && abs(Float(p.b) - t.z) <= tolerance
    }

    /// Every flat tone the Cel orb is drawn in: the bands, the highlight and the ink.
    static var celTones: [SIMD3<Float>] {
        cel.bandTones.map { tone($0) } + [tone(1, lift: cel.specularTone), tone(cel.outlineTone)]
    }

    /// The share of the orb's opaque pixels that are one of Cel's flat tones.
    static func flatShare(_ pixel: (Int, Int) -> Pixel, size: Int) -> (share: Double, opaque: Int) {
        let tones = celTones
        var opaque = 0, flat = 0
        for y in 0..<size {
            for x in 0..<size {
                let p = pixel(x, y)
                guard p.a == 255 else { continue }
                opaque += 1
                if tones.contains(where: { matches(p, $0) }) { flat += 1 }
            }
        }
        return (Double(flat) / Double(max(opaque, 1)), opaque)
    }

    @Test(arguments: [0.0, 7.3, 41.3])
    func celIsDrawnInAFewFlatTones(time: Double) throws {
        // Cel shading: the lit area is the bands, the hard highlight and the
        // ink, nothing in between. A little slack for pixels where the GPU
        // rounds a channel the other way.
        let (pixel, size) = try Self.render(size: 256, time: time, marks: Self.towers(at: time), theme: Self.hardCel)
        let (share, opaque) = Self.flatShare(pixel, size: size)
        #expect(opaque > 1000)
        #expect(share >= 0.98, "only \(Int(share * 100))% of the orb's pixels are one of Cel's \(Self.celTones.count) tones at t=\(time)")
    }

    @Test(arguments: [0.0, 7.3])
    func ferrofluidStaysSmooth(time: Double) throws {
        // The default theme keeps its soft gradients: most of it is none of Cel's tones.
        let (pixel, size) = try Self.render(size: 256, time: time, theme: .ferrofluid)
        let (share, _) = Self.flatShare(pixel, size: size)
        #expect(share < 0.5, "\(Int(share * 100))% of Ferrofluid's pixels look cel-shaded at t=\(time)")
    }

    @Test(arguments: [0.0, 7.3])
    func celSilhouetteHasAnInkOutline(time: Double) throws {
        // Coming in from the left edge, the first pixel on the orb is ink: a
        // dark orange, darker than the shadow band.
        let (pixel, size) = try Self.render(size: 256, time: time, theme: .cel)
        let ink = Self.tone(Self.cel.outlineTone)
        let shadow = Self.tone(Self.cel.bandTones[0])
        // A spike tip thinner than a pixel can leave the odd row without ink.
        var rows = 0, inked = 0, dark = 0
        for y in stride(from: 0, to: size, by: 2) {
            guard let x = (0..<size).first(where: { pixel($0, y).a == 255 }) else { continue }
            rows += 1
            let p = pixel(x, y)
            if Self.matches(p, ink) { inked += 1 }
            if Float(p.r) < shadow.x - 10 { dark += 1 }
        }
        #expect(rows > 40)
        #expect(Double(inked) >= 0.9 * Double(rows), "\(inked) of \(rows) rows start with ink at t=\(time)")
        #expect(Double(dark) >= 0.9 * Double(rows), "\(dark) of \(rows) rows start darker than the shadow band")
    }

    /// Working sessions whose towers stand round the side of the ball facing
    /// the viewer at `time`, leaning across the body behind them.
    static func towers(at time: Double) -> [Mark] {
        let views: [SIMD3<Float>] = [[0.5, 0.3, 0.8], [-0.6, 0.2, 0.75], [0.1, -0.6, 0.8], [0.7, -0.4, 0.6], [-0.3, 0.7, 0.65]]
        return views.enumerated().map { i, view in
            Mark(
                anchor: OrbRenderer.objectDirection(forView: view, time: time), pull: 0.5, valley: 0.04,
                liveState: .working, phase: Float(i), sessionID: "tower\(i)")
        }
    }

    /// Cel with some of its settings changed.
    static func cel(_ change: (inout OrbTheme.Cel) -> Void) -> OrbTheme {
        var theme = OrbTheme.cel
        var c = cel
        change(&c)
        theme.shading = .cel(c)
        return theme
    }

    /// Cel with hard band edges. At test sizes the orb is small enough that
    /// the one-pixel easing at band edges covers a good share of it, which
    /// would hide whether the bands themselves are flat.
    static let hardCel = cel { $0.edgeSoftness = 0 }

    /// Ink pixels on the orb, not in its outer outline: ink with no
    /// transparent pixel within `margin` of it.
    static func interiorInk(_ pixel: (Int, Int) -> Pixel, size: Int, margin: Int = 4) -> Int {
        let ink = tone(cel.outlineTone)
        var count = 0
        for y in margin..<(size - margin) {
            for x in margin..<(size - margin) where matches(pixel(x, y), ink, tolerance: 6) {
                var nearEdge = false
                for dy in -margin...margin where !nearEdge {
                    for dx in -margin...margin where pixel(x + dx, y + dy).a == 0 { nearEdge = true; break }
                }
                if !nearEdge { count += 1 }
            }
        }
        return count
    }

    @Test(arguments: [0.0, 2.0])
    func celInteriorLinesThinOutAsTheThresholdRises(time: Double) throws {
        // Raising the threshold never adds interior ink, and the highest
        // threshold leaves fewer lines than none at all: the silhouette and
        // its first pixels stay put either way. Two steps can tie, where the
        // edges' depths already cluster — the surface's height budget moves
        // the drawn ball's size, and with it which steps tie.
        let thresholds: [Float] = [0.0, 0.15, 0.4, 10]
        let renders = try thresholds.map { t in
            try Self.render(size: 256, time: time, marks: Self.towers(at: time), theme: Self.cel { $0.interiorLineThreshold = t })
        }
        let counts = renders.map { Self.interiorInk($0.pixel, size: $0.size) }
        for i in 1..<counts.count {
            #expect(counts[i] <= counts[i - 1], "threshold \(thresholds[i]) left \(counts[i]) ink pixels, \(thresholds[i - 1]) left \(counts[i - 1])")
        }
        #expect(counts.last! < counts[0], "the highest threshold left \(counts.last!) ink pixels, no threshold left \(counts[0])")
        let size = renders[0].size
        for render in renders.dropFirst() {
            for y in 0..<size {
                let edge = (0..<size).first { render.pixel($0, y).a == 255 }
                let base = (0..<size).first { renders[0].pixel($0, y).a == 255 }
                #expect(edge == base, "the silhouette moved in row \(y)")
                if let edge, let base, edge == base {
                    let a = render.pixel(edge, y), b = renders[0].pixel(base, y)
                    #expect(a.r == b.r && a.g == b.g && a.b == b.b, "the outer outline changed in row \(y)")
                }
            }
        }
    }

    @Test(arguments: [0.0, 2.0, 7.3])
    func celBreaksIntoAFewBigShapes(time: Double) throws {
        // Lit from smoothed normals, the bands make a few big shapes: count
        // connected regions of one tone (8-connected; ink is lines, not a
        // region) across the lit half of the core's disc, where fine detail
        // would break the bands into specks. A rough guard, not an exact count.
        let (pixel, size) = try Self.render(size: 512, time: time, marks: Self.towers(at: time), theme: Self.hardCel)
        let tones = Self.celTones
        let ink = tones.count - 1
        let c = Double(size) / 2, core = c * Double(OrbGeometry.projectionScale) * 0.85
        let light = OrbLook.lightDirection
        var label = [Int](repeating: -1, count: size * size)
        for i in 0..<(size * size) {
            let dx = Double(i % size) + 0.5 - c, dy = c - (Double(i / size) + 0.5)
            guard (dx * dx + dy * dy).squareRoot() < core, dx * Double(light.x) + dy * Double(light.y) > 0 else { continue }
            let p = pixel(i % size, i / size)
            guard p.a == 255, let t = tones.firstIndex(where: { Self.matches(p, $0) }), t != ink else { continue }
            label[i] = t
        }
        var seen = [Bool](repeating: false, count: size * size)
        var regions = 0
        for start in 0..<(size * size) where label[start] >= 0 && !seen[start] {
            var stack = [start]
            seen[start] = true
            while let i = stack.popLast() {
                let x = i % size, y = i / size
                for dy in -1...1 {
                    for dx in -1...1 {
                        let nx = x + dx, ny = y + dy
                        guard nx >= 0, ny >= 0, nx < size, ny < size else { continue }
                        let j = ny * size + nx
                        if !seen[j] && label[j] == label[i] { seen[j] = true; stack.append(j) }
                    }
                }
            }
            regions += 1
        }
        #expect(regions <= Self.maxCelRegions, "\(regions) tone regions on the lit core at t=\(time): too busy")
    }

    /// The most tone regions Cel may break the lit half of its core into at
    /// 512 px. It measured 24–48 at the sample times (the earlier, noisier
    /// Cel measured 28–52), so this guards against a return to specks
    /// rather than pinning the exact look.
    static let maxCelRegions = 60

    @Test(arguments: OrbTheme.all, [1, 4])
    func rendersMultisampledAsTheAppDoes(theme: OrbTheme, sampleCount: Int) throws {
        // The app draws with 4× MSAA, which Cel's depth attachment and
        // framebuffer reads have to support too.
        let device = try #require(MTLCreateSystemDefaultDevice())
        try #require(device.supportsTextureSampleCount(sampleCount))
        let renderer = try OrbRenderer(
            device: device, colorPixelFormat: .bgra8Unorm, sampleCount: sampleCount, theme: theme)
        renderer.marks = [Self.waitingMark(at: 800_000_000)]
        let size = 128
        let texture = try renderer.renderOffscreen(width: size, height: size, time: 2, sampleCount: sampleCount)
        var bytes = [UInt8](repeating: 0, count: size * size * 4)
        texture.getBytes(&bytes, bytesPerRow: size * 4, from: MTLRegionMake2D(0, 0, size, size), mipmapLevel: 0)
        #expect(bytes[3] == 0, "corner should be transparent")
        let centre = ((size / 2) * size + size / 2) * 4
        let alpha = bytes[centre + 3]
        #expect(theme.isTranslucent ? alpha > 0 && alpha < 255 : alpha == 255,
                "centre should be drawn (opaque, unless see-through), got alpha \(alpha)")
        let p = Pixel(r: bytes[centre + 2], g: bytes[centre + 1], b: bytes[centre], a: bytes[centre + 3])
        if ThemeTests.isAchromatic(theme) {
            #expect(ThemeTests.chroma(p) < 0.04, "centre should be \(theme.name)'s neutral, got \(p)")
        } else {
            #expect(Self.hueDistance(Self.hue(p), Self.hue(Self.pixel(theme.color))) <= 20,
                    "centre should be \(theme.name)'s colour, got \(p)")
        }
    }

    @Test(arguments: OrbTheme.all)
    func fallbackWithoutFramebufferReadsStillDraws(theme: OrbTheme) throws {
        // GPUs that can't read the framebuffer get one ink hull and no
        // interior-line pass; build that path here too.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(
            device: device, colorPixelFormat: .bgra8Unorm, depthPixelFormat: .depth32Float, sampleCount: 1,
            theme: theme, readsFramebuffer: false)
        let (pixel, size) = try Self.pixels(renderer: renderer, size: 128, time: 2)
        #expect(pixel(0, 0).a == 0)
        let alpha = pixel(size / 2, size / 2).a
        #expect(theme.isTranslucent ? alpha > 0 && alpha < 255 : alpha == 255)
    }

    @Test func celPosesHoldForAWholeStep() throws {
        // On twos: two moments inside one step render the very same pose
        // while the spin is held (a drag holds it), and the next step renders
        // a different one. A waiting session's rattling tower is on, so the
        // fluid's clock is stepped too.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .cel)
        let step = 1 / (try #require(OrbTheme.cel.stepRate))
        var clock = OrbClock(stepRate: OrbTheme.cel.stepRate)
        var wall = 800_000_000.0
        renderer.marks = [Self.waitingMark(at: wall)]
        func frame(_ elapsed: Double, spinRate: Double = 0) throws -> [UInt8] {
            wall += 0.03  // the wall clock moves on every frame; only a new step reads it
            clock.tick(elapsed: elapsed, wall: { wall }, spinRate: spinRate)
            return try Self.bytes(renderer: renderer, clock: clock)
        }
        let first = try frame(5 * step + 0.1 * step)
        let second = try frame(5 * step + 0.9 * step)
        #expect(first == second, "two moments in one step drew different frames")
        let next = try frame(6 * step + 0.1 * step)
        #expect(first != next, "the next step should move on")
    }

    @Test func celsSpinKeepsMovingWithinAStep() throws {
        // The spin's clock is not stepped: with the spin running, two moments
        // in one step are the same pose turned a little further, so a stepped
        // theme's orb turns smoothly while its boops hold.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .cel)
        let step = 1 / (try #require(OrbTheme.cel.stepRate))
        var clock = OrbClock(stepRate: OrbTheme.cel.stepRate)
        var wall = 800_000_000.0
        renderer.marks = [Self.waitingMark(at: wall)]
        func frame(_ elapsed: Double) throws -> [UInt8] {
            wall += 0.03
            clock.tick(elapsed: elapsed, wall: { wall })
            return try Self.bytes(renderer: renderer, clock: clock)
        }
        let first = try frame(5 * step + 0.1 * step)
        let second = try frame(5 * step + 0.9 * step)
        #expect(first != second, "the spin should move on within a step")
    }

    @Test func themesSwitchAtRuntime() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let switching = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        let ferrofluid = try Self.bytes(renderer: switching, time: 2)
        switching.theme = .cel
        let cel = try Self.bytes(renderer: switching, time: 2)
        let freshCel = try Self.bytes(
            renderer: OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .cel), time: 2)
        #expect(cel == freshCel, "switching to Cel should draw what a Cel renderer draws")
        #expect(cel != ferrofluid)
        switching.theme = .ferrofluid
        #expect(try Self.bytes(renderer: switching, time: 2) == ferrofluid, "switching back should restore Ferrofluid")
    }

    static func waitingMark(at wall: Double) -> Mark {
        let anchor = OrbRenderer.objectDirection(forView: [0.3, 0.2, 0.93], time: 0)
        let s = Double(anchor.x), y = Double(anchor.y), z = Double(anchor.z)
        var session = OrbSession(
            id: "waiting", anchor: SIMD3<Double>(s, y, z),
            at: Date(timeIntervalSinceReferenceDate: wall - 600), parentPID: 0, cwd: nil)
        session.liveState = .waiting
        session.waitingSince = Date(timeIntervalSinceReferenceDate: wall - 1)
        session.questionCount = 3
        session.questionTimes = [Date(timeIntervalSinceReferenceDate: wall - 1)]
        session.lastEventAt = Date(timeIntervalSinceReferenceDate: wall - 1)
        return OrbMarks.marks(from: [session], now: Date(timeIntervalSinceReferenceDate: wall))[0]
    }

    static func bytes(renderer: OrbRenderer, time: Double) throws -> [UInt8] {
        flatten(try pixels(renderer: renderer, size: 128, time: time))
    }

    static func bytes(renderer: OrbRenderer, clock: OrbClock) throws -> [UInt8] {
        flatten(try pixels(
            renderer: renderer, size: 128, time: clock.time, wallTime: clock.wallTime, spinTime: clock.spinTime))
    }

    static func flatten(_ image: (pixel: (Int, Int) -> Pixel, size: Int)) -> [UInt8] {
        let size = image.size
        return (0..<size * size).flatMap { i -> [UInt8] in
            let p = image.pixel(i % size, i / size)
            return [p.r, p.g, p.b, p.a]
        }
    }

    @Test(arguments: OrbTheme.all, [0.0, 7.3])
    func cornersAreTransparentAndCentreIsTheThemesColour(theme: OrbTheme, time: Double) throws {
        let (pixel, size) = try Self.render(size: 256, time: time, theme: theme)
        let last = size - 1

        for (x, y) in [(0, 0), (last, 0), (0, last), (last, last)] {
            #expect(pixel(x, y).a == 0, "corner (\(x), \(y)) should be transparent")
        }

        let centre = pixel(size / 2, size / 2)
        if theme.isTranslucent {
            // Drawn, but the desktop shows through.
            #expect(centre.a > 0 && centre.a < 255, "\(theme.name) centre should be see-through, got alpha \(centre.a)")
        } else {
            #expect(centre.a == 255, "centre should be opaque, got alpha \(centre.a)")
        }
        if ThemeTests.isAchromatic(theme) {
            // No hue to match: the centre is the neutral body, dark.
            #expect(ThemeTests.chroma(centre) < 0.04 && ThemeTests.luma(centre) < 0.3,
                    "\(theme.name) centre should be its dark neutral, got \(centre)")
            return
        }
        let h = Self.hue(centre), want = Self.hue(Self.pixel(theme.color))
        #expect(Self.hueDistance(h, want) <= 15, "\(theme.name) centre hue \(h)° should be its colour's \(want)°")
    }

    /// A theme colour (0...1) as an opaque 8-bit pixel.
    static func pixel(_ c: SIMD3<Float>) -> Pixel {
        let b = (c * Float(255)).rounded(.toNearestOrEven)
        return Pixel(r: UInt8(b.x), g: UInt8(b.y), b: UInt8(b.z), a: 255)
    }

    /// The angle between two hues, 0...180.
    static func hueDistance(_ a: Double, _ b: Double) -> Double {
        let d = abs(a - b).truncatingRemainder(dividingBy: 360)
        return min(d, 360 - d)
    }

    /// Spread over the hour before the warble's clock wraps, so rare
    /// alignments of swells, crests and blobs get a chance to show up.
    static let sampleTimes: [Double] = [0, 3, 7.3] + (0..<29).map { Double($0) * 123.7 + 41.3 }

    @Test(arguments: OrbTheme.all, sampleTimes)
    func orbFillsAboutTheExpectedDisc(theme: OrbTheme, time: Double) throws {
        // A ring just inside the core is always on the ball: the hit-test
        // takes the core's disc and, past it, the ball's own swell, so a
        // click on the ball the user sees never falls through it. A
        // see-through body is drawn there too, just not opaque: the hit-test
        // is the disc, not the alpha, so it still catches the click.
        let (pixel, size) = try Self.render(size: 256, time: time, theme: theme)
        let core = CGFloat(size) / 2 * CGFloat(OrbGeometry.projectionScale)
        let c = Double(size) / 2
        for k in 0..<16 {
            let angle = Double(k) * .pi / 8
            let x = Int(c + Double(core * 0.9) * cos(angle)), y = Int(c + Double(core * 0.9) * sin(angle))
            let a = pixel(x, y).a
            #expect(theme.isTranslucent ? a > 0 : a == 255, "(\(x), \(y)) should be on the ball at t=\(time), alpha \(a)")
        }
    }
}
