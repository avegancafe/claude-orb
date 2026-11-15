import Testing
@testable import OrbKit

/// The animation clock: on twos for a stepped theme, every clock the renderer
/// reads holds still within a step and moves on together at the next one; for
/// a continuous theme it follows time exactly.
struct OrbClockTests {
    let rate = OrbTheme.cel.stepRate ?? 12
    var step: Double { 1 / rate }

    @Test func holdsWithinAStepAndMovesOnTogether() {
        var clock = OrbClock(stepRate: rate)
        var wall = 1_000.0
        let first = clock.tick(elapsed: 2.01, wall: { wall }, spinPaused: false)
        #expect(first)
        clock.tick(elapsed: 2.01 + step, wall: { wall }, spinPaused: false)
        let held = (clock.time, clock.wallTime, clock.spinTime)

        wall = 1_000.05
        let sameStep = clock.tick(elapsed: 2.01 + step * 1.5, wall: { wall }, spinPaused: false)
        #expect(!sameStep)
        #expect(clock.time == held.0 && clock.wallTime == held.1 && clock.spinTime == held.2)

        let nextStep = clock.tick(elapsed: 2.01 + step * 2, wall: { wall }, spinPaused: false)
        #expect(nextStep)
        #expect(clock.time > held.0)
        #expect(clock.wallTime == 1_000.05)
        #expect(clock.spinTime > held.2)
    }

    @Test func timeLandsOnTheStepGrid() {
        var clock = OrbClock(stepRate: rate)
        clock.tick(elapsed: 3.7, wall: { 0 }, spinPaused: false)
        let steps = clock.time * rate
        #expect(steps == steps.rounded())
        #expect(clock.time <= 3.7 && 3.7 - clock.time < step)
    }

    @Test func spinHoldsStillWhilePaused() {
        var clock = OrbClock(stepRate: rate)
        clock.tick(elapsed: 1, wall: { 0 }, spinPaused: false)
        clock.tick(elapsed: 1.5, wall: { 0 }, spinPaused: false)
        let spin = clock.spinTime
        for k in 1...10 {
            clock.tick(elapsed: 1.5 + (Double(k) + 0.5) * step, wall: { 0 }, spinPaused: true)
            #expect(clock.spinTime == spin)
        }
        // Unpaused, it picks up from where it held, one step at a time.
        clock.tick(elapsed: 1.5 + 11.5 * step, wall: { 0 }, spinPaused: false)
        #expect(abs(clock.spinTime - (spin + step)) < 1e-9)
    }

    @Test func continuousFollowsTimeEveryTick() {
        var clock = OrbClock(stepRate: nil)
        var ticks = 0
        for k in 0..<5 where clock.tick(elapsed: 2 + Double(k) * 0.01, wall: { 0 }, spinPaused: false) { ticks += 1 }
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
            clock.tick(elapsed: elapsed, wall: { 0 }, spinPaused: false)
            #expect(clock.spinTime >= last && clock.spinTime - last <= 1.0 / 30 + step + 1e-9)
            last = clock.spinTime
        }
        #expect(abs(clock.spinTime - (elapsed - 10 - 1.0 / 30)) < step + 1e-9)
    }
}
