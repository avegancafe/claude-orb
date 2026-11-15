import Foundation
import Metal
import simd
import Testing
@testable import OrbKit

/// Jelly: see-through red jello with chunks of firmer gelatin hanging in it.
/// The render lets a backdrop show through, tinted red, and the chunks stay
/// inside, lag the body's moves and settle.
struct JellyChunkTests {
    static func rotation(_ angle: Float, _ axis: SIMD3<Float>) -> simd_float4x4 {
        simd_float4x4(simd_quatf(angle: angle, axis: simd_normalize(axis)))
    }

    /// No part of any chunk past `reach`, and `reach` well inside the
    /// lowest the surface ever gets.
    static func expectInside(_ chunks: JellyChunks, at time: Double) {
        for (i, chunk) in chunks.chunks.enumerated() {
            let far = simd_length(chunks.centres[i]) + chunk.boundingRadius
            #expect(far <= chunks.style.reach + 1e-4, "chunk \(i) reaches \(far) at t=\(time)")
        }
    }

    @Test func theyHangWellInsideTheSurface() {
        let style = JellyChunks.Style.standard
        #expect(style.reach < OrbLook.jellyInnerSurface - 0.05)
        let chunks = JellyChunks(style: style)
        #expect((4...7).contains(chunks.chunks.count))
        for c in chunks.chunks {
            #expect(simd_length(c.rest) + c.boundingRadius + style.drift + style.waveCoupling * OrbLook.waveMaxHeight
                    <= style.reach + 1e-5)
            #expect(c.tone >= style.tones.lowerBound && c.tone <= style.tones.upperBound)
        }
        // Spread out: no two overlap at rest.
        for i in chunks.chunks.indices {
            for j in chunks.chunks.indices where j > i {
                let a = chunks.chunks[i], b = chunks.chunks[j]
                #expect(simd_distance(a.rest, b.rest) > a.boundingRadius + b.boundingRadius)
            }
        }
    }

    @Test func theyStayInsideThroughALongRunOfSpinsClicksAndTrembles() {
        // Two minutes of the worst the body does, all at once: violent turns
        // that jump direction, the biggest click squash wobbling about a
        // changing axis, a full tremble, waves at their highest, and a force
        // click every 0.4 s.
        var chunks = JellyChunks()
        var rng = SplitMix64(seed: 42)
        var orientation = simd_quatf(angle: 0, axis: [0, 1, 0])
        var spin = SIMD3<Float>(0, 3, 0)
        var squashAxis = SIMD3<Float>(0, 1, 0)
        var impacts: [JellyChunks.Impact] = []
        var biggestLag: Float = 0
        let dt = 1.0 / 60
        for step in 0..<(120 * 60) {
            let t = 1000 + Double(step) * dt
            if step % 18 == 0 {
                spin = SIMD3(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) * 30
                squashAxis = simd_normalize(SIMD3(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) + [0, 0, 1e-3])
            }
            if step % 24 == 0 {
                let d = simd_normalize(SIMD3(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) + [0, 1e-3, 0])
                impacts.append(JellyChunks.Impact(direction: d, share: 2, time: t))
            }
            if simd_length(spin) > 0 {
                orientation = simd_quatf(angle: simd_length(spin) * Float(dt), axis: simd_normalize(spin)) * orientation
            }
            let swing = OrbLook.bodyWobbleMax * Float(sin(2 * .pi * OrbLook.bodyWobbleRate * t))
            let a = simd_float3x3(columns: (squashAxis * squashAxis.x, squashAxis * squashAxis.y, squashAxis * squashAxis.z))
            let squash = matrix_identity_float3x3 + swing * (1.5 * a - 0.5 * matrix_identity_float3x3)
            var tremble = Anticipation.Style.jelly
            tremble.amplitude *= OrbLook.anticipationMaxLevel
            let shake = SIMD3<Float>(Float(sin(t * 41)), Float(cos(t * 37)), Float(sin(t * 29))) * tremble.amplitude
            var model = simd_float4x4(orientation) * simd_float4x4(columns: (
                SIMD4(squash.columns.0, 0), SIMD4(squash.columns.1, 0), SIMD4(squash.columns.2, 0), [0, 0, 0, 1]))
            model.columns.3 = SIMD4(shake, 1)
            let wave = OrbLook.waveMaxHeight * Float(sin(t * 7))
            chunks.advance(to: t, model: model, waveHeight: { _ in wave }, impacts: impacts)
            impacts.removeAll { t - $0.time > 1 }
            Self.expectInside(chunks, at: t)
            biggestLag = max(biggestLag, chunks.lags.map(simd_length).max() ?? 0)
        }
        // And it wasn't held still: they were thrown about.
        #expect(biggestLag > 0.1, "the chunks barely moved: \(biggestLag)")
    }

    /// Lags in the rest frame while the body turns about y: `still` seconds
    /// at rest, `turning` seconds at `speed` radians a second, then held.
    static func turn(still: Double, turning: Double, speed: Float, held: Double)
        -> (chunks: JellyChunks, early: [[SIMD3<Float>]], settled: JellyChunks)
    {
        var chunks = JellyChunks()
        var angle: Float = 0
        var early: [[SIMD3<Float>]] = []
        let dt = 1.0 / 60
        var t = 500.0
        var duringTurn: JellyChunks?
        for step in 0..<Int((still + turning + held) * 60) {
            t += dt
            let at = Double(step) * dt
            if at >= still && at < still + turning { angle += speed * Float(dt) }
            chunks.advance(to: t, model: rotation(angle, [0, 1, 0]))
            if at >= still && at < still + 0.12 { early.append(chunks.lags) }
            if at < still + turning { duringTurn = chunks }
        }
        return (duringTurn ?? chunks, early, chunks)
    }

    @Test func theyLagASuddenTurnThenSettle() {
        let speed: Float = 3
        let run = Self.turn(still: 1, turning: 0.4, speed: speed, held: 8)
        let homes = run.chunks.chunks.indices.map { run.chunks.home($0, at: run.chunks.time ?? 0, wave: 0) }
        // Left behind: each chunk trails the way the body carries it.
        for lags in run.early.suffix(3) {
            for (i, lag) in lags.enumerated() {
                let carried = simd_cross(SIMD3<Float>(0, speed, 0), homes[i])
                guard simd_length(carried) > 0.05 else { continue }  // too near the axis to be carried far
                #expect(simd_dot(lag, carried) < 0, "chunk \(i) should trail the turn: lag \(lag)")
            }
        }
        let peak = run.early.flatMap { $0.map(simd_length) }.max() ?? 0
        #expect(peak > 0.01, "a sudden turn should leave the chunks behind: \(peak)")
        // Then they settle where the body carries them.
        let still = run.settled.lags.map(simd_length).max() ?? 1
        #expect(still < 2e-3, "the chunks should settle: lag \(still)")
    }

    @Test func aClickShovesThemAwayFromTheRock() {
        var chunks = JellyChunks()
        let model = matrix_identity_float4x4
        chunks.advance(to: 10, model: model)
        let hit = SIMD3<Float>(0, 0, 1)
        let impact = JellyChunks.Impact(direction: hit, share: 1, time: 10.01)
        var peak: Float = 0
        var t = 10.0
        for _ in 0..<30 {
            t += 1.0 / 60
            chunks.advance(to: t, model: model, impacts: [impact])
            for lag in chunks.lags { peak = max(peak, -simd_dot(lag, hit)) }
        }
        #expect(peak > 0.02, "a rock should push the chunks in, away from where it lands: \(peak)")
        for _ in 0..<(8 * 60) {
            t += 1.0 / 60
            chunks.advance(to: t, model: model, impacts: [impact])
        }
        #expect((chunks.lags.map(simd_length).max() ?? 1) < 2e-3)
    }

    @Test func goingBackOrAGapStartsAgainAtRest() {
        var chunks = JellyChunks()
        chunks.advance(to: 10, model: matrix_identity_float4x4)
        chunks.advance(to: 10.05, model: Self.rotation(0.5, [0, 1, 0]))
        #expect((chunks.lags.map(simd_length).max() ?? 0) > 0.01)
        var back = chunks
        back.advance(to: 9, model: matrix_identity_float4x4)
        #expect(back.lags.allSatisfy { $0 == .zero })
        chunks.advance(to: 10.05 + OrbLook.waveMaxCatchUp + 1, model: matrix_identity_float4x4)
        #expect(chunks.lags.allSatisfy { $0 == .zero })
    }
}

@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct JellyRenderTests {
    typealias Pixel = OffscreenRenderTests.Pixel
    static let size = 256

    /// The core's radius on screen, in pixels.
    static var coreRadius: Float { Float(size) / 2 * OrbGeometry.projectionScale }

    /// Pixels within `share` of the core's radius of the middle.
    static func inside(_ share: Float) -> [(Int, Int)] {
        let c = Float(size) / 2, r = coreRadius * share
        return (0..<size * size).compactMap { i in
            let x = i % size, y = i / size
            let dx = Float(x) + 0.5 - c, dy = Float(y) + 0.5 - c
            return dx * dx + dy * dy <= r * r ? (x, y) : nil
        }
    }

    /// A premultiplied pixel laid over an opaque grey `backdrop` (0...1), as
    /// the window server does: one channel's 8-bit value.
    static func over(_ p: Pixel, _ backdrop: Float) -> SIMD3<Float> {
        let keep = 1 - Float(p.a) / 255
        return SIMD3(Float(p.r), Float(p.g), Float(p.b)) + keep * backdrop * 255
    }

    static func luma(_ c: SIMD3<Float>) -> Float { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    @Test(arguments: [0.0, 2.0, 7.3])
    func itIsSeeThroughInsideItsSilhouette(time: Double) throws {
        let (pixel, size) = try OffscreenRenderTests.render(size: Self.size, time: time, theme: .jelly)
        for (x, y) in [(0, 0), (size - 1, 0), (0, size - 1), (size - 1, size - 1)] {
            #expect(pixel(x, y).a == 0)
        }
        let body = Self.inside(0.97)
        let seeThrough = body.filter { pixel($0.0, $0.1).a < 255 }.count
        #expect(body.allSatisfy { pixel($0.0, $0.1).a > 0 }, "the whole body is drawn")
        #expect(Double(seeThrough) / Double(body.count) > 0.9, "only \(seeThrough) of \(body.count) let the desktop through")
        // Thick in the middle, thin at the edge: the middle hides more.
        func meanAlpha(_ points: [(Int, Int)]) -> Float {
            points.map { Float(pixel($0.0, $0.1).a) }.reduce(0, +) / Float(points.count)
        }
        let middle = Self.inside(0.2), edge = Set(Self.inside(0.97).map { $0.0 * 1000 + $0.1 })
            .subtracting(Self.inside(0.85).map { $0.0 * 1000 + $0.1 }).map { ($0 / 1000, $0 % 1000) }
        #expect(meanAlpha(middle) > meanAlpha(edge) + 15, "middle α \(meanAlpha(middle)), edge α \(meanAlpha(edge))")
    }

    /// Mean luma difference inside the body between the frame laid over
    /// white and over a darker grey: how much of a checker's contrast shows
    /// through (0 for an opaque body), and the share of pixels tinted red
    /// over white.
    static func throughAndTint(_ pixel: (Int, Int) -> Pixel) -> (contrast: Float, red: Float) {
        let body = Self.inside(0.9)
        var shows: Float = 0, red: Float = 0
        for (x, y) in body {
            let white = Self.over(pixel(x, y), 1), grey = Self.over(pixel(x, y), 0.45)
            shows += Self.luma(white) - Self.luma(grey)
            if white.x > white.y + 40 && white.x > white.z + 40 { red += 1 }
        }
        return (shows / Float(body.count), red / Float(body.count))
    }

    @Test(arguments: [0.0, 2.0])
    func aBackdropShowsThroughTintedRed(time: Double) throws {
        let (pixel, _) = try OffscreenRenderTests.render(size: Self.size, time: time, theme: .jelly)
        let (contrast, red) = Self.throughAndTint(pixel)
        // A checker's white and grey squares still differ through the jello
        // (over a tenth of their contrast, on average; more at the clear
        // edges, less through the deep middle)...
        let full = 0.55 * 255 as Float
        #expect(contrast > 0.1 * full, "the backdrop barely shows through: Δ \(contrast) of \(full)")
        // ...but everything behind it is tinted red.
        #expect(red > 0.9, "only \(red) of the body tinted red over white")
        // The control: an opaque body lets nothing through.
        let (opaque, _) = Self.throughAndTint(
            try OffscreenRenderTests.render(size: Self.size, time: time, theme: .ferrofluid).pixel)
        #expect(opaque == 0)
    }

    /// Jelly with the chunks taken out.
    static var emptyJelly: OrbTheme {
        var theme = OrbTheme.jelly
        guard case .jelly(var j) = theme.shading else { fatalError("Jelly isn't jelly-shaded") }
        j.chunks.count = 0
        theme.shading = .jelly(j)
        return theme
    }

    @Test func theChunksAreDenserThanTheJelloRoundThem() throws {
        // With the chunks, the body hides more of what's behind it: they
        // block the view where they hang.
        let with = try OffscreenRenderTests.render(size: Self.size, time: 2, theme: .jelly)
        let without = try OffscreenRenderTests.render(size: Self.size, time: 2, theme: Self.emptyJelly)
        var denser = 0, lighter = 0
        for (x, y) in Self.inside(0.8) {
            let d = Int(with.pixel(x, y).a) - Int(without.pixel(x, y).a)
            if d > 12 { denser += 1 } else if d < -2 { lighter += 1 }
        }
        #expect(denser > 300, "only \(denser) pixels are denser where the chunks hang")
        // (A few can: bright glow raises alpha, and a darker chunk face
        // takes its place.)
        #expect(lighter * 10 < denser, "\(lighter) pixels got clearer with chunks in, \(denser) denser")
    }

    @Test func theChunksRideTheOrbAsItTurns() throws {
        // The same moment at two spins: the chunks keep their places in the
        // rest frame, so on screen they move with the orb.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .jelly)
        let a = try OffscreenRenderTests.pixels(renderer: renderer, size: Self.size, time: 3, wallTime: 3, spinTime: 3)
        let restA = renderer.chunks.centres
        let b = try OffscreenRenderTests.pixels(renderer: renderer, size: Self.size, time: 3, wallTime: 3, spinTime: 3 + 20)
        #expect(zip(restA, renderer.chunks.centres).allSatisfy { simd_distance($0, $1) < 1e-5 })
        let changed = Self.inside(0.8).filter { a.pixel($0.0, $0.1).a != b.pixel($0.0, $0.1).a }.count
        #expect(changed > 300, "only \(changed) pixels changed as the orb turned")
    }

    @Test func aRealClickSwaysTheChunks() throws {
        // Through the renderer: a rock dropped on the front of the jello
        // (the fluid's impact) shoves the chunks; without it they barely lag.
        let device = try #require(MTLCreateSystemDefaultDevice())
        func run(click: Bool) throws -> Float {
            let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .jelly)
            var peak: Float = 0
            for k in 0...36 {
                let t = 20 + Double(k) / 60
                if click, k == 6 {
                    let front = OrbRenderer.objectDirection(forView: [0, 0, 1], time: t, rotationSpeed: OrbTheme.jelly.motion.rotationSpeed)
                    renderer.fluid.poke(ClickRipple.Impulse(direction: front, share: 1))
                }
                _ = try renderer.renderOffscreen(width: 32, height: 32, time: t)
                peak = max(peak, renderer.chunks.lags.map(simd_length).max() ?? 0)
            }
            return peak
        }
        let quiet = try run(click: false), clicked = try run(click: true)
        #expect(clicked > 0.02 && clicked > 5 * quiet, "clicked lag \(clicked), quiet \(quiet)")
    }

    @Test func aDragTurnSwaysTheChunksThenTheySettle() throws {
        // Through the renderer: turning the orb by hand (`rotation`, as a
        // drag does) leaves the chunks behind for a moment; held, they settle.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .jelly)
        var angle: Float = 0, peak: Float = 0
        for k in 0...(7 * 30) {
            let t = 40 + Double(k) / 30
            if k > 6 && k <= 12 { angle += 0.1 }  // 3 radians a second, for a fifth of a second
            renderer.rotation = simd_quatf(angle: angle, axis: [0, 1, 0])
            _ = try renderer.renderOffscreen(width: 32, height: 32, time: t)
            if k <= 20 { peak = max(peak, renderer.chunks.lags.map(simd_length).max() ?? 0) }
        }
        #expect(peak > 0.01, "a drag should leave the chunks behind: \(peak)")
        let settled = renderer.chunks.lags.map(simd_length).max() ?? 1
        #expect(settled < 2e-3, "the chunks should settle once the drag stops: \(settled)")
    }

    @Test func otherThemesHaveNoChunks() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: .jelly)
        #expect(renderer.chunks.chunks.count == OrbLook.jellyChunkCount)
        renderer.theme = .ferrofluid
        #expect(renderer.chunks.chunks.isEmpty)
        #expect(!OrbTheme.ferrofluid.isTranslucent && OrbTheme.jelly.isTranslucent)
        #expect(!OrbTheme.jelly.hasInk, "clear, bright edges: no ink round the jello")
    }

    @Test func itsRedIsNotThePins() {
        // Cherry crimson leans blue of red; the pin leans orange.
        let body = OffscreenRenderTests.hue(OffscreenRenderTests.pixel(OrbTheme.jelly.color))
        let pin = OffscreenRenderTests.hue(OffscreenRenderTests.pixel(OrbLook.pinColor))
        #expect(OffscreenRenderTests.hueDistance(body, pin) >= 15, "body \(body)°, pin \(pin)°")
        #expect(body > 330 && body < 360)
    }
}
