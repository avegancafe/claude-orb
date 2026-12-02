import Foundation
import Metal
import simd
import Testing
@testable import OrbKit

/// Magnets, valleys and erosion: the curves, which sessions get drawn, how
/// magnets pull, and that a mark really changes the render at its anchor.
struct OrbMarksTests {
    // MARK: Curves

    @Test func pullGrowsWithWorkButLessEachMinute() {
        #expect(OrbMarks.pull(workSeconds: 0) == OrbLook.towerMinHeight)
        let pulls = (0...40).map { OrbMarks.pull(workSeconds: Double($0) * 300) }
        let steps = zip(pulls.dropFirst(), pulls).map { $0 - $1 }
        for step in steps { #expect(step > 0) }
        for (later, earlier) in zip(steps.dropFirst(), steps) { #expect(later < earlier) }
        for pull in pulls { #expect(pull <= OrbLook.towerMaxHeight) }
        #expect(OrbMarks.pull(workSeconds: 1e9) > OrbLook.towerMaxHeight * 0.999)
    }

    @Test func valleysGrowWithPullAndTimeThenSaturate() {
        #expect(OrbMarks.valley(workSeconds: 0) == 0)
        let valleys = [60.0, 600, 3600, 36_000].map { OrbMarks.valley(workSeconds: $0) }
        for (later, earlier) in zip(valleys.dropFirst(), valleys) { #expect(later > earlier) }
        for v in valleys { #expect(v <= OrbLook.valleyMaxHeight) }
        // Always well short of the tower that made it.
        #expect(OrbLook.valleyMaxHeight < OrbLook.towerMinHeight / 2)
    }

    @Test func erosionHalvesEveryHalfLife() {
        let h = OrbLook.erosionHalfLife
        #expect(OrbMarks.erosion(age: 0) == 1)
        #expect(OrbMarks.erosion(age: -60) == 1)
        #expect(abs(OrbMarks.erosion(age: h) - 0.5) < 1e-6)
        #expect(abs(OrbMarks.erosion(age: 2 * h) - 0.25) < 1e-6)
        // A debug scale of 1000 does a half-life's erosion in a thousandth of the time.
        #expect(abs(OrbMarks.erosion(age: h / 1000, scale: 1000) - 0.5) < 1e-6)
    }

    @Test func erosionScaleComesFromTheEnvironment() {
        let name = OrbMarks.erosionScaleVariable
        #expect(OrbMarks.erosionScale(environment: [:]) == 1)
        #expect(OrbMarks.erosionScale(environment: [name: "1000"]) == 1000)
        #expect(OrbMarks.erosionScale(environment: [name: "0"]) == 1)
        #expect(OrbMarks.erosionScale(environment: [name: "-3"]) == 1)
        #expect(OrbMarks.erosionScale(environment: [name: "fast"]) == 1)
    }

    // MARK: Which sessions get marks

    static let now = Date(timeIntervalSince1970: 1_800_000_000)

    static func session(
        _ id: String, idle: TimeInterval = 0, state: LiveState = .done, questions: Int = 2, work: Double = 600
    ) -> OrbSession {
        var s = OrbSession(id: id, anchor: [0, 0, 1], at: now.addingTimeInterval(-idle - 60), parentPID: 0, cwd: nil)
        s.lastEventAt = now.addingTimeInterval(-idle)
        s.liveState = state
        s.questionCount = questions
        s.workSeconds = work
        return s
    }

    @Test func valleysAreErodedFromTheLastEventButPullsAreNot() throws {
        let h = OrbLook.erosionHalfLife
        let mark = try #require(OrbMarks.marks(from: [Self.session("a", idle: h)], now: Self.now).first)
        #expect(abs(mark.valley - OrbMarks.valley(workSeconds: 600) / 2) < 1e-6)
        #expect(mark.pull == OrbMarks.pull(workSeconds: 600))
    }

    @Test func onlyTheMostRecentSessionsAreDrawn() {
        let sessions = (0..<100).map { Self.session("s\($0)", idle: Double($0) * 60) }
        let marks = OrbMarks.marks(from: sessions, now: Self.now, limit: 10)
        #expect(marks.count == 10)
        // Most recent first: the least eroded.
        for (a, b) in zip(marks, marks.dropFirst()) { #expect(a.valley >= b.valley) }
    }

    @Test func fadedMarksDropOutButOngoingOnesStay() {
        let ancient = 30 * OrbLook.erosionHalfLife
        var ended = Self.session("old", idle: ancient)
        ended.endedAt = ended.lastEventAt
        let gone = OrbMarks.marks(from: [ended], now: Self.now)
        #expect(gone.isEmpty)
        // Still open (done with its turn, not ended): its tower stays.
        let open = OrbMarks.marks(from: [Self.session("open", idle: ancient)], now: Self.now)
        #expect(open.count == 1 && open[0].hasMagnet)
        let waiting = OrbMarks.marks(from: [Self.session("w", idle: ancient, state: .waiting)], now: Self.now)
        #expect(waiting.count == 1)
    }

    @Test func phasesAreFixedPerSession() throws {
        let a = try #require(OrbMarks.marks(from: [Self.session("one")], now: Self.now).first)
        let b = try #require(OrbMarks.marks(from: [Self.session("one")], now: Self.now).first)
        let c = try #require(OrbMarks.marks(from: [Self.session("two")], now: Self.now).first)
        #expect(a.phase == b.phase)
        #expect(a.phase != c.phase)
        #expect((0..<(2 * .pi)).contains(a.phase))
    }

    // MARK: Magnets

    static func mark(_ state: LiveState, work: [Double] = [], phase: Float = 1.2) -> Mark {
        Mark(anchor: [0, 0, 1], pull: 0.4, valley: 0.05, liveState: state, phase: phase, workTimes: work)
    }

    @Test func aMagnetLastsUntilTheSessionEnds() {
        // Through every turn and the pauses between them...
        #expect(Self.mark(.working).hasMagnet)
        #expect(Self.mark(.waiting).hasMagnet)
        #expect(Self.mark(.done).hasMagnet)
        // ...until it ends.
        var ended = Self.mark(.done)
        ended.ended = true
        #expect(!ended.hasMagnet)
        #expect(ended.target(at: 10) == 0)
    }

    @Test func betweenTurnsTheMagnetFluttersOnlyGently() {
        let idle = Self.mark(.done)
        for t in stride(from: 0.0, to: 120, by: 0.1) {
            #expect(abs(idle.target(at: t) - 0.4) <= 0.4 * OrbLook.idleFlutterAmount + 1e-6)
        }
        #expect(OrbLook.idleFlutterAmount < OrbLook.flutterAmount / 2)
    }

    @Test func sessionsHandWhetherTheyEndedToTheirMark() throws {
        var s = Self.session("e")
        #expect(try #require(OrbMarks.marks(from: [s], now: Self.now).first).ended == false)
        s.endedAt = Self.now
        #expect(try #require(OrbMarks.marks(from: [s], now: Self.now).first).ended)
    }

    @Test func aMagnetPullsRoundItsBaseFlutteringWithinBounds() {
        let mark = Self.mark(.working)
        let targets = stride(from: 0.0, to: 120, by: 0.05).map { mark.target(at: $0) }
        for t in targets { #expect(abs(t - 0.4) <= 0.4 * OrbLook.flutterAmount + 1e-6) }
        // It does flutter, in held steps rather than smoothly.
        #expect(Set(targets).count > 10)
        #expect(Set(targets).count < targets.count / 10)
    }

    @Test func flutterIsBoundedAndAveragesOutToTheBasePull() {
        let flutter = Flutter(interval: OrbLook.flutterInterval, amount: OrbLook.flutterAmount, seed: 7)
        let samples = stride(from: 0.0, to: 20_000, by: 0.5).map { flutter.value(at: $0) }
        for v in samples { #expect(abs(v) <= OrbLook.flutterAmount) }
        let mean = samples.reduce(0, +) / Float(samples.count)
        #expect(abs(mean) < OrbLook.flutterAmount * 0.05, "flutter averages \(mean), not 0")
        // Changes come at irregular moments, about one per interval.
        var changes: [Double] = []
        var last = flutter.value(at: 0)
        for t in stride(from: 0.0, to: 1000, by: 0.01) {
            let v = flutter.value(at: t)
            if v != last { changes.append(t); last = v }
        }
        #expect(abs(Double(changes.count) - 1000 / OrbLook.flutterInterval) < 1000 / OrbLook.flutterInterval * 0.1)
        let gaps = zip(changes.dropFirst(), changes).map { $0 - $1 }
        #expect(gaps.min()! < 1 && gaps.max()! > 3)
    }

    @Test func aWaitingMagnetFluttersNoFasterThanAnyOther() {
        // Waiting shakes the tower sideways (`WaitingRattleTests`); its pull
        // keeps the ordinary, unhurried flutter.
        func changes(_ mark: Mark) -> Int {
            var count = 0, last = mark.target(at: 0)
            for t in stride(from: 0.0, to: 60, by: 0.02) {
                let v = mark.target(at: t)
                if v != last { count += 1; last = v }
            }
            return count
        }
        #expect(changes(Self.mark(.waiting)) <= changes(Self.mark(.working)) + 4)
    }

    @Test func workPullsHarderForAMomentThenEases() {
        let mark = Self.mark(.working, work: [10])
        let plain = Self.mark(.working)
        #expect(mark.target(at: 9.99) == plain.target(at: 9.99))
        #expect(abs(mark.target(at: 10) - plain.target(at: 10) - OrbLook.workPullBump) < 1e-6)
        let later = mark.target(at: 10 + 3 * OrbLook.workPullEase) - plain.target(at: 10 + 3 * OrbLook.workPullEase)
        #expect(later > 0 && later < OrbLook.workPullBump * 0.06)
    }

    @Test func sessionsHandTheirQuestionsAndWaitToTheirMark() throws {
        var s = Self.session("w", state: .waiting)
        s.questionTimes = (0..<10).reversed().map { Self.now.addingTimeInterval(Double(-$0) * 30) }  // oldest first, as asked
        s.waitingSince = Self.now.addingTimeInterval(-5)
        s.workTimes = [Self.now.addingTimeInterval(-2)]
        let mark = try #require(OrbMarks.marks(from: [s], now: Self.now).first)
        #expect(mark.questionTimes.count == 4)
        #expect(mark.workTimes == [Self.now.addingTimeInterval(-2).timeIntervalSinceReferenceDate])
        #expect(mark.questionTimes.max() == Self.now.timeIntervalSinceReferenceDate)
        #expect(mark.waitingSince == Self.now.addingTimeInterval(-5).timeIntervalSinceReferenceDate)
        // Done sessions aren't waiting, even with a stale waitingSince.
        s.liveState = .done
        let done = try #require(OrbMarks.marks(from: [s], now: Self.now).first)
        #expect(done.waitingSince == nil)
    }

    @Test func markDataFitsInSetVertexBytes() {
        let data = Array(repeating: Self.mark(.working), count: OrbLook.maxMarks)
            .flatMap { $0.shaderData(height: 0.4, speed: 1) }
        #expect(data.count * MemoryLayout<SIMD4<Float>>.stride <= 4096)
    }
}

/// The marks on the real render.
@Suite(.enabled(if: MTLCreateSystemDefaultDevice() != nil, "needs a Metal device"))
struct MarkRenderTests {
    typealias Pixel = OffscreenRenderTests.Pixel

    /// Mean colour difference over a square patch, 0...255.
    static func patchDifference(
        _ a: (Int, Int) -> Pixel, _ b: (Int, Int) -> Pixel, centre: (Int, Int), radius: Int
    ) -> Double {
        var total = 0.0, count = 0.0
        for y in (centre.1 - radius)...(centre.1 + radius) {
            for x in (centre.0 - radius)...(centre.0 + radius) {
                let p = a(x, y), q = b(x, y)
                total += (abs(Double(p.r) - Double(q.r)) + abs(Double(p.g) - Double(q.g))
                    + abs(Double(p.b) - Double(q.b))) / 3
                count += 1
            }
        }
        return total / count
    }

    @Test(arguments: [LiveState.done, .waiting, .working])
    func aMarkChangesTheRenderAtItsAnchorOnly(state: LiveState) throws {
        let time = 2.0
        let anchor = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time)
        let mark = Mark(anchor: anchor, pull: 0.4, valley: OrbLook.valleyMaxHeight, liveState: state, phase: 0.7)
        let (plain, size) = try OffscreenRenderTests.render(size: 256, time: time)
        let (marked, _) = try OffscreenRenderTests.render(size: 256, time: time, marks: [mark])

        // The anchor faces the viewer, so it lands in the middle of the image.
        let c = size / 2
        let atAnchor = Self.patchDifference(plain, marked, centre: (c, c), radius: 12)
        #expect(atAnchor > 4, "the mark barely changed its anchor: \(atAnchor)")
        // The far edge of the ball is well outside the tower and valley:
        // untouched (the fluid starts at rest, so there are no waves yet).
        let core = Double(size) / 2 * Double(OrbGeometry.projectionScale)
        let r = Int(core * 0.8)
        let away = Self.patchDifference(plain, marked, centre: (c - r, c), radius: 4)
        #expect(away < 1, "the mark changed pixels far from its anchor: \(away)")
        #expect(atAnchor > 10 * away)
    }

    @Test(arguments: OrbTheme.all)
    func marksStayInsideTheView(theme: OrbTheme) throws {
        // The worst cases, driven through the fluid: towers at the strongest
        // pull rising from flat (overshooting), then yanked by a question at
        // the top of the bounce, round the limb and facing the viewer.
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme)
        let start = 1000.0
        let views: [SIMD3<Float>] = [[1, 0, 0.05], [-1, 0.1, 0.05], [0, 1, 0.05], [0.2, -1, 0.05], [0, 0, 1], [0.6, 0.6, 0.5]]
        let marks = views.enumerated().map { i, view in
            Mark(
                anchor: OrbRenderer.objectDirection(forView: view, time: start), pull: OrbLook.towerMaxHeight,
                valley: OrbLook.valleyMaxHeight, liveState: i % 2 == 0 ? .waiting : .working, phase: Float(i),
                questionTimes: [start + 0.25], workTimes: [start + 0.2, start + 0.22, start + 0.24],
                sessionID: "s\(i)")
        }
        _ = try renderer.renderOffscreen(width: 64, height: 64, time: start)
        renderer.marks = marks
        let size = 256
        for t in stride(from: start + 0.05, through: start + 1.5, by: 0.05) {
            let (pixel, _) = try OffscreenRenderTests.pixels(renderer: renderer, size: size, time: t)
            let c = Double(size) / 2
            let limit = c * Double(OrbGeometry.viewFill) + 1.5
            var outside = 0
            for y in 0..<size {
                for x in 0..<size {
                    let dx = Double(x) + 0.5 - c, dy = Double(y) + 0.5 - c
                    if (dx * dx + dy * dy).squareRoot() > limit && pixel(x, y).a != 0 { outside += 1 }
                }
            }
            #expect(outside == 0, "\(outside) pixels drawn outside the view-fill circle \(t - start) s in")
        }
    }
}
