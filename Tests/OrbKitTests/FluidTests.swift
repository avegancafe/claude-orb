import Foundation
import Metal
import simd
import Testing
@testable import OrbKit

/// The fluid: the damped wave field and the towers magnets pull out of it.
struct FluidTests {
    static let levels = OrbMesh.icosphereLevels(subdivisions: OrbLook.meshSubdivisions)

    /// The standard fluid without raindrops, so a test sees only what it
    /// does itself. `RainTests` turn them on.
    static let dry: OrbTheme.Motion = {
        var m = OrbTheme.Motion.standard
        m.raindropStrength = 0
        return m
    }()

    static func fluid(_ motion: OrbTheme.Motion = dry) -> OrbFluid { OrbFluid(renderLevels: levels, motion: motion) }

    static let anchor = simd_normalize(SIMD3<Float>(0.3, 0.5, 0.8))

    /// `ended` defaults to whether the state is done: most tests here want
    /// a done mark to have ended (its magnet gone).
    static func mark(_ state: LiveState, ended: Bool? = nil, id: String = "a", anchor: SIMD3<Float> = anchor,
                     pull: Float = 0.5, questions: [Double] = [], work: [Double] = []) -> Mark {
        Mark(anchor: anchor, pull: pull, valley: 0.04, liveState: state, ended: ended ?? (state == .done),
             phase: 0.8, questionTimes: questions, workTimes: work, sessionID: id)
    }

    /// The most wave energy seen while stepping from `from` to `to`.
    static func peakEnergy(_ fluid: OrbFluid, from: Double, to: Double, marks: [Mark]) -> Double {
        var most = 0.0
        for t in stride(from: from, through: to, by: 0.1) {
            fluid.advance(to: t, marks: marks)
            most = max(most, fluid.energy)
        }
        return most
    }

    @Test func withNothingHappeningTheWavesSettleStill() {
        let fluid = Self.fluid()
        fluid.advance(to: 0, marks: [])
        var rng = SplitMix64(seed: 3)
        let n = fluid.points.count
        fluid.setWaves(height: (0..<n).map { _ in rng.nextSigned() * 0.02 }, speed: (0..<n).map { _ in rng.nextSigned() * 0.05 })
        let start = fluid.energy
        #expect(start > 0)
        for t in stride(from: 0.5, through: 20, by: 0.5) { fluid.advance(to: t, marks: []) }
        #expect(fluid.energy < start * 1e-4, "energy only fell from \(start) to \(fluid.energy)")
    }

    @Test func aStillFluidWithNoSessionsStaysFlat() {
        let fluid = Self.fluid()
        for t in stride(from: 0.0, through: 10, by: 0.5) { fluid.advance(to: t, marks: []) }
        #expect(fluid.energy == 0)
        #expect(fluid.renderHeights().allSatisfy { $0 == 0 })
    }

    @Test func aNewMagnetRaisesItsTowerWithAnOvershootAndAWaveThatSpreads() {
        let fluid = Self.fluid()
        fluid.advance(to: 0, marks: [])
        let live = [Self.mark(.working)]
        // Its tower rises from the flat surface, past its pull, and settles near it.
        var heights: [Float] = []
        var spread: [Double] = []
        for t in stride(from: 1.0 / 60, through: 4, by: 1.0 / 60) {
            fluid.advance(to: t, marks: live)
            heights.append(fluid.towerHeight("a"))
            if abs(t - t.rounded()) < 1e-6 || abs(t - 0.5) < 1e-6 { spread.append(fluid.spread(from: Self.anchor)) }
        }
        let target = live[0].target(at: 4)
        #expect(heights.first! < 0.1)
        #expect(heights.max()! > target * 1.15, "no overshoot: \(heights.max()!) vs \(target)")
        #expect(abs(heights.last! - target) < 0.05)
        // The energy starts at the anchor and moves outwards.
        #expect(spread[0] < 0.45, "the wave started \(spread[0]) rad from the anchor")
        for (later, earlier) in zip(spread.dropFirst(), spread) { #expect(later > earlier) }
    }

    @Test func aSnapBackSendsMoreThanAWorkEventOrAQuestion() {
        func run(_ change: (Mark) -> Mark) -> Double {
            let fluid = Self.fluid()
            let mark = Self.mark(.working)
            fluid.advance(to: 0, marks: [mark])
            for t in stride(from: 0.1, through: 3, by: 0.1) { fluid.advance(to: t, marks: [mark]) }
            return Self.peakEnergy(fluid, from: 3.1, to: 6, marks: [change(mark)])
        }
        let snapBack = run { var m = $0; m.liveState = .done; m.ended = true; return m }
        let turnDone = run { var m = $0; m.liveState = .done; return m }
        let work = run { var m = $0; m.workTimes = [3.05]; return m }
        let question = run { var m = $0; m.questionTimes = [3.05]; return m }
        #expect(work > 0 && question > 0)
        #expect(snapBack > 3 * work, "snap-back \(snapBack), work event \(work)")
        #expect(snapBack > question, "snap-back \(snapBack), question \(question)")
        #expect(question > work)
        // Finishing a turn isn't ending: the tower stays, so far less moves.
        #expect(snapBack > 10 * turnDone, "snap-back \(snapBack), end of turn \(turnDone)")
    }

    @Test func aSnapBackDipsPastTheSurfaceAndSettlesFlat() {
        let fluid = Self.fluid()
        var mark = Self.mark(.working)
        fluid.advance(to: 0, marks: [mark])
        mark.liveState = .done
        mark.ended = true
        var heights: [Float] = []
        for t in stride(from: 1.0 / 60, through: 5, by: 1.0 / 60) {
            fluid.advance(to: t, marks: [mark])
            heights.append(fluid.towerHeight("a"))
        }
        #expect(heights.min()! < -0.02, "no overshoot below the surface")
        #expect(heights.min()! >= -OrbLook.towerDipLimit)
        #expect(abs(heights.last!) < 0.01)
    }

    @Test func aShortSessionStillSnapsBackWhenItsMarkDropsOut() {
        // As the app runs it: session → marks → fluid. A session with a
        // second of work leaves too small a valley to be drawn, so its mark
        // leaves the list the moment it goes done; its tower must still
        // snap back rather than vanish.
        let fluid = Self.fluid()
        let start = Date(timeIntervalSinceReferenceDate: 1000)
        var session = OrbSession(id: "short", anchor: [0, 0.6, 0.8], at: start, parentPID: 0, cwd: nil)
        session.liveState = .working
        session.workSeconds = 1
        func marks(_ t: Double) -> [Mark] {
            OrbMarks.marks(from: [session], now: Date(timeIntervalSinceReferenceDate: t))
        }
        for t in stride(from: 1000.0, through: 1002, by: 0.25) { fluid.advance(to: t, marks: marks(t)) }
        let standing = fluid.towerHeight("short")
        #expect(standing > 0.2)
        session.liveState = .done
        session.endedAt = Date(timeIntervalSinceReferenceDate: 1002)
        #expect(marks(1002).isEmpty, "the test needs the mark to drop out")
        var lowest: Float = 1, energy = 0.0
        for t in stride(from: 1002.0 + 1.0 / 60, through: 1004, by: 1.0 / 60) {
            fluid.advance(to: t, marks: marks(t))
            lowest = min(lowest, fluid.towerHeight("short"))
            energy = max(energy, fluid.energy)
            if t < 1002.2 { #expect(fluid.lingeringMarks.map(\.sessionID) == ["short"]) }
        }
        #expect(lowest < -0.02, "the tower never dipped: it vanished instead of snapping back")
        #expect(energy > 0, "the snap-back sent no wave")
        // Once it has settled, it's forgotten.
        for t in stride(from: 1004.0, through: 1012, by: 0.5) { fluid.advance(to: t, marks: marks(t)) }
        #expect(fluid.lingeringMarks.isEmpty)
    }

    @Test func betweenTurnsTheTowerStandsQuietly() {
        // Done with its turn but still open: the magnet stays, fluttering
        // gently, so the tower keeps standing near its pull.
        let fluid = Self.fluid()
        let mark = Self.mark(.done, ended: false)
        fluid.advance(to: 0, marks: [mark])
        var heights: [Float] = []
        for t in stride(from: 0.25, through: 30, by: 0.25) {
            fluid.advance(to: t, marks: [mark])
            heights.append(fluid.towerHeight("a"))
        }
        let pull = mark.pull
        for h in heights { #expect(abs(h - pull) <= pull * OrbLook.idleFlutterAmount * 2.5 + 1e-3) }
    }

    @Test func itStaysStableOverALongBusyRun() {
        // Several towers coming and going, yanked and fluttering, for a minute
        // at the shipped grid and step: bounded, never blowing up.
        let fluid = Self.fluid()
        let anchors: [SIMD3<Float>] = [[1, 0, 0], [0, 1, 0], [0, 0, 1], [-0.6, -0.6, 0.5]]
        var most = 0.0
        for t in stride(from: 0.0, through: 60, by: 0.25) {
            let marks = anchors.enumerated().map { i, a in
                Self.mark(
                    (Int(t / 7) + i) % 3 == 0 ? .done : (i % 2 == 0 ? .waiting : .working),
                    id: "s\(i)", anchor: simd_normalize(a), pull: OrbLook.towerMaxHeight,
                    questions: stride(from: 0.0, through: t, by: 5).map { $0 + Double(i) },
                    work: stride(from: max(0, t - 4), through: t, by: 0.5).map { $0 })
            }
            fluid.advance(to: t, marks: marks)
            #expect(fluid.energy.isFinite)
            most = max(most, fluid.energy)
            for i in anchors.indices {
                // Waiting towers stretch, under their own, taller cap.
                #expect(abs(fluid.towerHeight("s\(i)")) <= OrbLook.towerHeightLimit(stretch: OrbLook.waitingStretch))
            }
        }
        for h in fluid.renderHeights() { #expect(abs(h) <= OrbLook.waveMaxHeight) }
        // Once it all stops, it all settles: nothing was left growing.
        let done = anchors.indices.map { Self.mark(.done, id: "s\($0)") }
        for t in stride(from: 60.25, through: 90, by: 0.25) { fluid.advance(to: t, marks: done) }
        #expect(fluid.energy < most * 1e-3, "energy \(fluid.energy) after settling, peak \(most)")
    }

    @Test func itStartsAtRestAndRestartsAfterAGap() {
        let fluid = Self.fluid()
        let live = [Self.mark(.working)]
        // Sessions already there when it starts stand still at their pull.
        fluid.advance(to: 100, marks: live)
        #expect(fluid.towerHeight("a") == live[0].target(at: 100))
        #expect(fluid.energy == 0)
        // Asking for the same moment changes nothing.
        fluid.advance(to: 100.5, marks: [Self.mark(.done)])
        let energy = fluid.energy, height = fluid.towerHeight("a")
        fluid.advance(to: 100.5, marks: [Self.mark(.done)])
        #expect(fluid.energy == energy && fluid.towerHeight("a") == height)
        #expect(energy > 0)
        // A long gap (a sleep): back to rest, no snap-back catching up.
        fluid.advance(to: 100.5 + OrbLook.waveMaxCatchUp + 1, marks: [Self.mark(.done)])
        #expect(fluid.energy == 0)
        #expect(fluid.towerHeight("a") == 0)
        // Going back in time also starts again.
        fluid.advance(to: 50, marks: live)
        #expect(fluid.energy == 0)
    }

    @Test func renderHeightsCoverTheRenderMeshAndInterpolate() {
        let fluid = Self.fluid()
        fluid.advance(to: 0, marks: [])
        let n = fluid.points.count
        fluid.setWaves(height: (0..<n).map { Float($0 % 7) * 0.001 }, speed: [Float](repeating: 0, count: n))
        let heights = fluid.renderHeights()
        #expect(heights.count == Self.levels.positions.count)
        let parents = Self.levels.parents[n - 12]
        #expect(abs(heights[n] - (heights[Int(parents.x)] + heights[Int(parents.y)]) / 2) < 1e-7)
    }

    // MARK: Valleys

    @Test func aSnapBackLeavesASmallerValleyThatErodes() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var session = OrbSession(id: "v", anchor: [0, 0, 1], at: now.addingTimeInterval(-3600), parentPID: 0, cwd: nil)
        session.workSeconds = 1800
        session.lastEventAt = now
        session.liveState = .done
        session.endedAt = now
        let mark = try #require(OrbMarks.marks(from: [session], now: now).first)
        #expect(mark.valley > 0)
        #expect(mark.valley < mark.pull / 2)
        let later = try #require(
            OrbMarks.marks(from: [session], now: now.addingTimeInterval(OrbLook.erosionHalfLife)).first)
        #expect(abs(later.valley - mark.valley / 2) < 1e-6)
    }
}

/// The fluid on the real render.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct FluidRenderTests {
    /// How far the silhouette reaches from the centre along `angle`, in pixels.
    static func reach(_ pixel: (Int, Int) -> OffscreenRenderTests.Pixel, size: Int, angle: Double) -> Double {
        let c = Double(size) / 2
        var r = c - 1
        while r > 0 {
            let x = Int(c + r * cos(angle)), y = Int(c - r * sin(angle))
            if pixel(x, y).a > 0 { return r }
            r -= 0.5
        }
        return 0
    }

    @Test(arguments: OrbTheme.all)
    func withNoSessionsTheOrbIsASmoothBall(theme: OrbTheme) throws {
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: 4, theme: theme)
        let reaches = (0..<64).map { Self.reach(pixel, size: size, angle: Double($0) / 64 * 2 * .pi) }
        #expect(reaches.max()! - reaches.min()! <= 2, "silhouette varies \(reaches.min()!)...\(reaches.max()!) px")
    }

    @Test func aTowerWhoseMarkDropsOutIsStillDrawnSnappingBack() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
        let anchor = OrbRenderer.objectDirection(forView: [0, 0, 1], time: 1000.2)
        renderer.marks = [Mark(anchor: anchor, pull: 0.5, valley: 0, liveState: .working, phase: 0.2, sessionID: "s")]
        _ = try renderer.renderOffscreen(width: 64, height: 64, time: 1000)
        renderer.marks = []
        let (gone, size) = try OffscreenRenderTests.pixels(renderer: renderer, size: 128, time: 1000.2)
        let (bare, _) = try OffscreenRenderTests.render(size: 128, time: 1000.2)
        #expect(renderer.towerHeights["s"].map { abs($0) > 0.01 } == true)
        let c = size / 2
        let changed = MarkRenderTests.patchDifference(gone, bare, centre: (c, c), radius: 10)
        #expect(changed > 2, "the snapping-back tower wasn't drawn: \(changed)")
    }

    @Test(arguments: OrbTheme.all)
    func oneWorkingSessionRaisesOneTowerAtItsAnchor(theme: OrbTheme) throws {
        // Anchored just in front of the right-hand limb, so its tower sticks
        // out sideways past the ball.
        let time = 4.0
        let anchor = OrbRenderer.objectDirection(forView: [1, 0, 0.1], time: time)
        let mark = Mark(anchor: anchor, pull: 0.5, valley: 0, liveState: .working, phase: 0.3, sessionID: "t")
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, marks: [mark], theme: theme)
        let reaches = (0..<64).map { Self.reach(pixel, size: size, angle: Double($0) / 64 * 2 * .pi) }
        let ball = reaches.sorted()[32]
        let raised = reaches.enumerated().filter { $0.element > ball + 6 }.map(\.offset)
        #expect(!raised.isEmpty, "no tower sticks out")
        // Only round the right-hand side (angle 0): one tower, where it belongs.
        for i in raised { #expect(i <= 4 || i >= 60, "something sticks out at \(Double(i) / 64 * 360)°") }
    }
}
