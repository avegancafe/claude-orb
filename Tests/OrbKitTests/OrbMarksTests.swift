import Foundation
import Metal
import simd
import Testing
@testable import OrbKit

/// Peaks, valleys and erosion: the curves, which sessions get drawn, how live
/// state moves them, and that a mark really changes the render at its anchor.
struct OrbMarksTests {
    // MARK: Curves

    @Test func peaksGrowWithEachQuestionButLessEachTime() {
        #expect(OrbMarks.peakHeight(questionCount: 0) == 0)
        let heights = (0...20).map { OrbMarks.peakHeight(questionCount: $0) }
        let steps = zip(heights.dropFirst(), heights).map { $0 - $1 }
        for step in steps { #expect(step > 0) }
        for (later, earlier) in zip(steps.dropFirst(), steps) { #expect(later < earlier) }
        for h in heights { #expect(h <= OrbLook.peakMaxHeight) }
        let atGrowth = OrbMarks.peakHeight(questionCount: Int(OrbLook.peakGrowthQuestions))
        #expect(abs(atGrowth - OrbLook.peakMaxHeight * (1 - exp(-1))) < 1e-5)
    }

    @Test func valleysDeepenLogarithmicallyAndCap() {
        #expect(OrbMarks.valleyDepth(workSeconds: 0) == 0)
        let oneMinute = OrbMarks.valleyDepth(workSeconds: 60)
        #expect(abs(oneMinute - OrbLook.valleyDepthPerLogMinute * log(2)) < 1e-6)
        #expect(OrbMarks.valleyDepth(workSeconds: 600) > oneMinute)
        #expect(OrbMarks.valleyDepth(workSeconds: 1e9) == OrbLook.valleyMaxDepth)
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

    @Test func marksAreErodedFromTheLastEvent() throws {
        let h = OrbLook.erosionHalfLife
        let mark = try #require(OrbMarks.marks(from: [Self.session("a", idle: h)], now: Self.now).first)
        #expect(abs(mark.peakHeight - OrbMarks.peakHeight(questionCount: 2) / 2) < 1e-6)
        #expect(abs(mark.valleyDepth - OrbMarks.valleyDepth(workSeconds: 600) / 2) < 1e-6)
    }

    @Test func onlyTheMostRecentSessionsAreDrawn() {
        let sessions = (0..<100).map { Self.session("s\($0)", idle: Double($0) * 60) }
        let marks = OrbMarks.marks(from: sessions, now: Self.now, limit: 10)
        #expect(marks.count == 10)
        // Most recent first: the least eroded.
        for (a, b) in zip(marks, marks.dropFirst()) { #expect(a.peakHeight >= b.peakHeight) }
    }

    @Test func fadedMarksDropOutButLiveOnesStay() {
        let ancient = 30 * OrbLook.erosionHalfLife
        let gone = OrbMarks.marks(from: [Self.session("old", idle: ancient)], now: Self.now)
        #expect(gone.isEmpty)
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

    // MARK: Motion

    static func mark(_ state: LiveState) -> Mark {
        Mark(anchor: [0, 0, 1], peakHeight: 0.3, valleyDepth: 0.1, liveState: state, phase: 1.2)
    }

    @Test func aWaitingPeakTwitches() {
        let frames = stride(from: 0.0, to: 3.0, by: 1.0 / 30).map { Self.mark(.waiting).shaderData(at: $0) }
        let heights = frames.map { $0[0].w }
        let tips = frames.map { SIMD3<Float>($0[1].x, $0[1].y, $0[1].z) }
        #expect(heights.max()! - heights.min()! > 0.3 * OrbLook.peakTwitchHeight * 0.3)
        #expect(tips.contains { simd_dot($0, [0, 0, 1]) < cos(OrbLook.peakTwitchLean * 0.2) })
        // Small: never more than the twitch allows.
        for h in heights { #expect(abs(h - 0.3) <= 0.3 * OrbLook.peakTwitchHeight + 1e-5) }
        // No ripple: that's for working.
        #expect(frames.allSatisfy { $0[2].x == 0 })
    }

    @Test func aWorkingValleyRipples() {
        let a = Self.mark(.working).shaderData(at: 0), b = Self.mark(.working).shaderData(at: 0.5)
        #expect(a[2].x == OrbLook.valleyRippleAmplitude)
        #expect(a[2].y != b[2].y)
        // The peak holds still.
        #expect(a[0] == b[0] && a[1] == b[1])
    }

    @Test func aDoneMarkIsStill() {
        let a = Self.mark(.done).shaderData(at: 0), b = Self.mark(.done).shaderData(at: 4.2)
        #expect(a == b)
        #expect(a[2].x == 0)
    }

    @Test func markDataFitsInSetVertexBytes() {
        let data = Array(repeating: Self.mark(.working), count: OrbLook.maxMarks).flatMap { $0.shaderData(at: 0) }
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
        let mark = Mark(anchor: anchor, peakHeight: 0.4, valleyDepth: 0.15, liveState: state, phase: 0.7)
        let (plain, size) = try OffscreenRenderTests.render(size: 256, time: time)
        let (marked, _) = try OffscreenRenderTests.render(size: 256, time: time, marks: [mark])

        // The anchor faces the viewer, so it lands in the middle of the image.
        let c = size / 2
        let atAnchor = Self.patchDifference(plain, marked, centre: (c, c), radius: 12)
        #expect(atAnchor > 4, "the mark barely changed its anchor: \(atAnchor)")
        // The far edge of the ball is well outside the valley: all but
        // untouched (a spike the valley cleared can have overhung it).
        let r = Int(OrbGeometry.hitRadius(viewSide: CGFloat(size)) * 0.8)
        let away = Self.patchDifference(plain, marked, centre: (c - r, c), radius: 4)
        #expect(away < 1, "the mark changed pixels far from its anchor: \(away)")
        #expect(atAnchor > 10 * away)
    }

    @Test(arguments: [0.0, 1.3, 2.0, 5.5, 9.1])
    func marksStayInsideTheView(time: Double) throws {
        // Full-size marks of every kind spread round the orb, including the limb.
        let views: [SIMD3<Float>] = [[1, 0, 0.05], [-1, 0.1, 0.05], [0, 1, 0.05], [0.2, -1, 0.05], [0, 0, 1], [0.6, 0.6, 0.5]]
        let states: [LiveState] = [.waiting, .working, .done]
        let marks = views.enumerated().map { i, view in
            Mark(
                anchor: OrbRenderer.objectDirection(forView: view, time: time),
                peakHeight: OrbLook.peakMaxHeight, valleyDepth: OrbLook.valleyMaxDepth,
                liveState: states[i % 3], phase: Float(i))
        }
        let (pixel, size) = try OffscreenRenderTests.render(size: 256, time: time, marks: marks)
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
}
