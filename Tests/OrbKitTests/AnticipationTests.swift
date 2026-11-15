import simd
import Testing
@testable import OrbKit

/// Anticipation: the whole orb trembles while a session waits on the user.
struct AnticipationTests {
    static func mark(_ state: LiveState, id: String, waitingSince: Double? = nil) -> Mark {
        Mark(anchor: [0, 0, 1], pull: 0.5, valley: 0.04, liveState: state, ended: state == .done, phase: 0.8,
             waitingSince: state == .waiting ? (waitingSince ?? 0) : nil, sessionID: id)
    }

    /// How far the transform moves the orb's centre, and how far it turns
    /// or squashes a point on its surface (beyond that shift).
    static func displacement(_ m: simd_float4x4) -> (shift: Float, surface: Float) {
        let centre = m * SIMD4<Float>(0, 0, 0, 1)
        var most: Float = 0
        for p in [SIMD3<Float>(1, 0, 0), [0, 1, 0], [0, 0, 1], simd_normalize(SIMD3<Float>(1, 1, 1))] {
            let moved = m * SIMD4<Float>(p, 1)
            most = max(most, simd_length(SIMD3(moved.x, moved.y, moved.z) - SIMD3(centre.x, centre.y, centre.z) - p))
        }
        return (simd_length(SIMD3(centre.x, centre.y, centre.z)), most)
    }

    @Test(arguments: OrbTheme.all)
    func stillWithNobodyWaiting(theme: OrbTheme) {
        var a = Anticipation()
        let marks = [Self.mark(.working, id: "w"), Self.mark(.done, id: "d")]
        for k in 0...600 {
            let t = Double(k) / 60
            a.advance(to: t, marks: marks)
            #expect(a.level == 0)
            #expect(a.transform(at: t, style: theme.anticipation) == matrix_identity_float4x4)
        }
    }

    @Test(arguments: OrbTheme.all)
    func trembleIsBoundedWithManyWaiting(theme: OrbTheme) {
        var a = Anticipation()
        // Six sessions, one waiting an hour.
        let marks = (0..<6).map { Self.mark(.waiting, id: "s\($0)", waitingSince: $0 == 0 ? -3600 : -10) }
        let style = theme.anticipation
        let maxShift = style.amplitude * OrbLook.anticipationMaxLevel * Float(3).squareRoot()
        var biggest: Float = 0
        for k in 0...1200 {
            let t = Double(k) / 60
            a.advance(to: t, marks: marks)
            #expect(a.level <= OrbLook.anticipationMaxLevel + 1e-6)
            let (shift, surface) = Self.displacement(a.transform(at: t, style: style))
            #expect(shift <= maxShift + 1e-5)
            // A slight tremble: never more than a few hundredths of the radius.
            #expect(surface <= 0.05, "\(theme.name): \(surface)")
            biggest = max(biggest, shift)
        }
        #expect(a.level == OrbLook.anticipationMaxLevel || abs(a.level - OrbLook.anticipationMaxLevel) < 1e-3)
        #expect(biggest > 0.3 * style.amplitude, "\(theme.name) should visibly tremble: \(biggest)")
    }

    @Test func itGrowsWithWaitingSessionsAndTheirWaitButStaysCapped() {
        let one = Anticipation.target(marks: [Self.mark(.waiting, id: "a", waitingSince: 0)], at: 0)
        let two = Anticipation.target(
            marks: [Self.mark(.waiting, id: "a", waitingSince: 0), Self.mark(.waiting, id: "b", waitingSince: 0)], at: 0)
        let long = Anticipation.target(marks: [Self.mark(.waiting, id: "a", waitingSince: 0)], at: 120)
        let many = Anticipation.target(marks: (0..<20).map { Self.mark(.waiting, id: "\($0)", waitingSince: 0) }, at: 9999)
        #expect(one == 1)
        #expect(two > one && long > one)
        #expect(many == OrbLook.anticipationMaxLevel)
    }

    @Test func itEasesInWithoutAJumpAndSettlesOut() {
        var a = Anticipation()
        let style = OrbTheme.ferrofluid.anticipation
        var previous: Float = 0
        var biggestStep: Float = 0
        var firstWaitingFrame: Float?
        var levelAfterASecond: Float = 0
        for k in 0...600 {
            let t = Double(k) / 60
            // Waiting from 1 s to 5 s.
            let marks = (1..<5).contains(t) ? [Self.mark(.waiting, id: "a", waitingSince: 1)] : [Self.mark(.working, id: "a")]
            a.advance(to: t, marks: marks)
            if t < 1 { #expect(a.transform(at: t, style: style) == matrix_identity_float4x4) }
            if t >= 1, firstWaitingFrame == nil { firstWaitingFrame = a.level }
            if abs(t - 2) < 1e-9 { levelAfterASecond = a.level }
            biggestStep = max(biggestStep, abs(a.level - previous))
            previous = a.level
        }
        #expect((firstWaitingFrame ?? 1) < 0.06, "no jump on the first frame: \(firstWaitingFrame ?? -1)")
        #expect(biggestStep < 0.06, "eases, frame by frame: \(biggestStep)")
        #expect(levelAfterASecond > 0.9, "in over about a second: \(levelAfterASecond)")
        // Waiting ended at 5 s; by 10 s it's still.
        #expect(a.level == 0)
    }

    @Test func aHeldPoseHoldsItsTremble() {
        // On twos (Cel), the same clock time draws the same pose.
        var a = Anticipation()
        let marks = [Self.mark(.waiting, id: "a", waitingSince: 0)]
        for k in 0...24 { a.advance(to: Double(k) / 12, marks: marks) }
        let pose = a.transform(at: 2, style: OrbTheme.cel.anticipation)
        a.advance(to: 2, marks: marks)
        #expect(a.transform(at: 2, style: OrbTheme.cel.anticipation) == pose)
    }

    @Test func jellyWobblesAndUrchinIsSlowAndMuffled() {
        let standard = OrbTheme.ferrofluid.anticipation
        #expect(OrbTheme.jelly.anticipation.squash > standard.squash)
        #expect(OrbTheme.urchin.anticipation.rate < standard.rate)
        #expect(OrbTheme.urchin.anticipation.amplitude < standard.amplitude)
    }
}
