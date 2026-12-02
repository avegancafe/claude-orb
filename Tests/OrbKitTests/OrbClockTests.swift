import Testing
@testable import OrbKit

/// The animation clock: on twos for a stepped theme, the pose's clocks hold
/// still within a step and move on together at the next one, while the spin's
/// clock keeps moving through it; for a continuous theme it follows time
/// exactly.
struct OrbClockTests {
    let rate = OrbTheme.cel.stepRate ?? 12
    var step: Double { 1 / rate }

    @Test func holdsWithinAStepWhileTheSpinKeepsMoving() {
        var clock = OrbClock(stepRate: rate)
        var wall = 1_000.0
        let first = clock.tick(elapsed: 2.01, wall: { wall })
        #expect(first)
        clock.tick(elapsed: 2.01 + step, wall: { wall })
        let held = (clock.time, clock.wallTime, clock.spinTime)

        wall = 1_000.05
        let sameStep = clock.tick(elapsed: 2.01 + step * 1.5, wall: { wall })
        #expect(!sameStep)
        // The pose holds...
        #expect(clock.time == held.0 && clock.wallTime == held.1)
        // ...while the spin runs on, so a stepped theme still turns smoothly.
        #expect(abs(clock.spinTime - held.2 - step * 0.5) < 1e-9)

        let nextStep = clock.tick(elapsed: 2.01 + step * 2, wall: { wall })
        #expect(nextStep)
        #expect(clock.time > held.0)
        #expect(clock.wallTime == 1_000.05)
        #expect(clock.spinTime > held.2)
    }

    @Test func aHeldSpinClockHoldsWithIt() {
        // While the user drags the orb, the spin's clock is held too: the
        // drag's own motion is what's drawn, step by step.
        var clock = OrbClock(stepRate: rate)
        clock.tick(elapsed: 2, wall: { 0 })
        clock.tick(elapsed: 2 + step * 1.5, wall: { 0 }, spinRate: 0)
        #expect(clock.spinTime == 0)
        clock.tick(elapsed: 2 + step * 2, wall: { 0 }, spinRate: 1)
        #expect(clock.spinTime > 0)
    }

    @Test func timeLandsOnTheStepGrid() {
        var clock = OrbClock(stepRate: rate)
        clock.tick(elapsed: 3.7, wall: { 0 })
        let steps = clock.time * rate
        #expect(steps == steps.rounded())
        #expect(clock.time <= 3.7 && 3.7 - clock.time < step)
    }

    @Test func continuousFollowsTimeEveryTick() {
        var clock = OrbClock(stepRate: nil)
        var ticks = 0
        for k in 0..<5 where clock.tick(elapsed: 2 + Double(k) * 0.01, wall: { 0 }) { ticks += 1 }
        #expect(ticks == 5)
        #expect(clock.time == 2.04)
        #expect(abs(clock.spinTime - 0.04) < 1e-9)
    }

    @Test func switchingThemesNeverJumpsTheSpin() {
        // Ferrofluid to Cel and back: the spin only ever moves forward, by
        // no more than the time that passed.
        var clock = OrbClock(stepRate: nil)
        var last = 0.0
        var elapsed = 10.0
        for frame in 0..<200 {
            if frame == 50 { clock.stepRate = rate }
            if frame == 150 { clock.stepRate = nil }
            elapsed += 1.0 / 30
            clock.tick(elapsed: elapsed, wall: { 0 })
            #expect(clock.spinTime >= last && clock.spinTime - last <= 1.0 / 30 + step + 1e-9)
            last = clock.spinTime
        }
        #expect(abs(clock.spinTime - (elapsed - 10 - 1.0 / 30)) < step + 1e-9)
    }
}
