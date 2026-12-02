import Testing
@testable import OrbKit

/// Cel's cadence: ones for fast action, twos for ordinary motion, threes
/// once calm, without flickering between them. What decides it is how fast
/// the orb's surface is moving (core radii per second).
struct OrbCadenceTests {
    typealias Style = OrbCadence.Style
    let style = Style()

    @Test func ordinaryMotionIsOnTwos() {
        var c = OrbCadence()
        let rate = c.update(now: 0, moved: 0.3)
        #expect(c.mode == .twos && rate == OrbLook.animationStepRate)
    }

    @Test func aFastSurfaceGoesToOnes() {
        var c = OrbCadence()
        c.update(now: 0, moved: style.fastMove + 0.5)
        #expect(c.mode == .ones && c.rate == style.onesRate)
    }

    @Test func aFastTurnGoesToOnes() {
        // The hand's turn is part of the same measure: a point on the
        // surface rides round at the turn's speed.
        var c = OrbCadence()
        c.update(now: 0, moved: style.fastMove + 0.5, dragging: true)
        #expect(c.mode == .ones)
    }

    @Test func anImpactGoesToOnesForABurst() {
        var c = OrbCadence()
        c.impact(at: 10)
        c.update(now: 10, moved: 0)
        #expect(c.mode == .ones)
        c.update(now: 10 + style.burst * 0.9, moved: 0)
        #expect(c.mode == .ones, "still in the burst")
        c.update(now: 10 + style.burst + 0.01, moved: 0)
        #expect(c.mode == .twos, "back on twos after it")
    }

    @Test func onesHaveHysteresis() {
        // Between the exit and entry bars, it stays on whichever it was on.
        let between = (style.fastMove + style.fastMoveExit) / 2
        var c = OrbCadence()
        c.update(now: 0, moved: between)
        #expect(c.mode == .twos, "not fast enough to enter ones")
        c.update(now: 0.1, moved: style.fastMove + 1)
        #expect(c.mode == .ones)
        c.update(now: 1, moved: between)
        #expect(c.mode == .ones, "not slow enough to leave them")
        c.update(now: 1.1, moved: style.fastMoveExit - 0.1)
        #expect(c.mode == .twos)
    }

    @Test func onesHoldAMomentOnceBegun() {
        // A blip over the bar doesn't flicker ones on and straight off.
        var c = OrbCadence()
        c.update(now: 0, moved: style.fastMove + 1)
        c.update(now: style.minOnes / 2, moved: 0)
        #expect(c.mode == .ones)
        c.update(now: style.minOnes + 0.01, moved: 0)
        #expect(c.mode == .twos)
    }

    @Test func aLongCalmEasesToThrees() {
        var c = OrbCadence()
        c.update(now: 0, moved: 0.3)
        c.update(now: style.idleAfter * 0.9, moved: 0)
        #expect(c.mode == .twos, "not calm long enough yet")
        c.update(now: style.idleAfter + 0.1, moved: 0)
        #expect(c.mode == .threes && c.rate == style.threesRate)
        // Anything moving brings twos straight back.
        c.update(now: style.idleAfter + 0.2, moved: 0.3)
        #expect(c.mode == .twos)
    }

    @Test func aDragIsNeverIdle() {
        var c = OrbCadence()
        c.update(now: 0, moved: 0, dragging: true)
        c.update(now: style.idleAfter * 3, moved: 0, dragging: true)
        #expect(c.mode != .threes)
    }

    @Test func steppingDownRatesNeverRunsTheClockBackwards() {
        // Ones to twos lands on a step that began before the pose on screen.
        var clock = OrbClock(stepRate: 24)
        clock.tick(elapsed: 1.05, wall: { 0 })  // pose at 25/24 s
        let before = clock.time
        clock.stepRate = 12
        clock.tick(elapsed: 1.06, wall: { 0 })  // twos' step began at 1.0 s
        #expect(clock.time >= before)
    }
}
