import simd
import Testing
@testable import OrbKit

/// The spring and kick schedule the orb's bounces are built from.
struct SpringTests {
    // MARK: Spring

    static let spring = Spring(frequency: 5.5, damping: 0.16)

    @Test func aKickStartsFromRestAndRingsDown() {
        #expect(Self.spring.response(after: -1) == 0)
        #expect(Self.spring.response(after: 0) == 0)
        // It bounces: up, then back down past rest.
        let samples = stride(from: 0.0, to: 3, by: 0.01).map { Self.spring.response(after: $0) }
        #expect(samples.max()! > 0.3)
        #expect(samples.min()! < -0.1)
        // ...and settles.
        #expect(abs(Self.spring.response(after: Self.spring.ringDownTime)) <= 0.01)
    }

    @Test func pilingKicksNeverPassTheLimit() {
        let kicks = (0..<50).map { Kick(time: Double($0) * 0.05, strength: 5) }
        for t in stride(from: 0.0, to: 4, by: 0.02) {
            #expect(abs(Self.spring.displacement(at: t, kicks: kicks, limit: 0.3)) <= 0.3)
        }
    }

    // MARK: Kick schedule

    static let schedule = KickSchedule(interval: 3.5, irregularity: 0.9, strength: 0.35, seed: 42)

    @Test func kicksAreFixedIrregularAndInTheirWindow() {
        let a = Self.schedule.kicks(from: 100, to: 200)
        #expect(a == Self.schedule.kicks(from: 100, to: 200))
        for kick in a {
            #expect((100...200).contains(kick.time))
            #expect(kick.strength >= 0.35 * 0.5 - 1e-9 && kick.strength <= 0.35 + 1e-9)
        }
        // About one per interval...
        #expect(abs(Double(a.count) - 100 / 3.5) <= 2)
        // ...but not on a beat.
        let gaps = zip(a.dropFirst(), a).map { $0.time - $1.time }
        #expect(gaps.max()! - gaps.min()! > 2)
        // Asking for a sub-window gives the same kicks there.
        #expect(Self.schedule.kicks(from: 150, to: 160) == a.filter { (150...160).contains($0.time) })
    }
}
