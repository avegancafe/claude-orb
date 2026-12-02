import CoreGraphics
import simd
import Testing
@testable import OrbKit

/// Turning the orb by hand: the arcball, the fling, the spin easing back,
/// the gestures, and the fluid sloshing as it turns.
struct DragSpinTests {
    static let view = CGSize(width: 300, height: 300)
    static var pointsPerUnit: Double { 150 * Double(OrbGeometry.projectionScale) }

    /// View points (origin bottom-left) to the orb's view units, as `OrbView` does.
    static func orbPoint(_ p: CGPoint) -> SIMD2<Float> {
        SIMD2(Float(Double(p.x - 150) / pointsPerUnit), Float(Double(p.y - 150) / pointsPerUnit))
    }

    // MARK: Arcball

    @Test(arguments: [(CGPoint(x: 150, y: 150), CGPoint(x: 185, y: 165)),
                      (CGPoint(x: 130, y: 180), CGPoint(x: 115, y: 135)),
                      (CGPoint(x: 175, y: 130), CGPoint(x: 155, y: 170))])
    func thePointUnderThePointerStaysUnderIt(press: CGPoint, to: CGPoint) throws {
        // Mid-spin, after an earlier turn: the real hit path finds the
        // surface point pressed, and the turned orb carries it to the pointer.
        let spinTime = 3.7
        var spin = OrbSpin()
        spin.begin(at: [0.1, -0.2], time: 0)
        spin.move(to: [0.4, 0.1], time: 0.1)
        spin.end(time: 1)
        for k in 1...300 { spin.advance(to: 1 + Double(k) / 60) }
        let grabbed = try #require(OrbGeometry.surfaceDirection(
            at: press, spinTime: spinTime, viewSize: Self.view, rotation: spin.rotation))

        spin.begin(at: Self.orbPoint(press), time: 10)
        spin.move(to: Self.orbPoint(to), time: 10.2)
        let model = OrbRenderer.modelMatrix(spinTime: spinTime, rotation: spin.rotation)
        let seen = model * SIMD4<Float>(grabbed, 0)
        let target = Self.orbPoint(to)
        #expect(abs(seen.x - target.x) < 1e-4 && abs(seen.y - target.y) < 1e-4, "\(seen) vs \(target)")
        #expect(seen.z > 0)
    }

    @Test func offTheBallThePointerHoldsTheRim() {
        let p = OrbSpin.arcballPoint([3, 4])
        #expect(abs(simd_length(p) - 1) < 1e-6 && p.z == 0)
    }

    // MARK: Fling and ease-back

    static func flung(speedPerFrame: Float = 0.08) -> OrbSpin {
        var spin = OrbSpin()
        spin.begin(at: [-0.5, 0], time: 0)
        for k in 1...6 { spin.move(to: [-0.5 + Float(k) * speedPerFrame, 0], time: Double(k) / 60) }
        spin.end(time: 6.0 / 60)
        return spin
    }

    @Test func aFlingCarriesOnThenRunsDownAndTheSpinEasesBack() {
        var spin = Self.flung()
        let atRelease = spin.rotation
        #expect(simd_length(spin.velocity) > 1, "a swipe flings")
        #expect(spin.spinRate == 0)
        var previous = atRelease
        var previousRate = 0.0
        for k in 1...600 {
            let t = 6.0 / 60 + Double(k) / 60
            spin.advance(to: t)
            // No snap: each frame turns by at most the fling's top speed.
            let step = simd_normalize(spin.rotation * previous.inverse).angle
            #expect(step <= OrbLook.flingMaxSpeed / 60 + 1e-4)
            #expect(spin.spinRate >= previousRate)
            previous = spin.rotation
            previousRate = spin.spinRate
        }
        #expect(spin.velocity == .zero)
        #expect(spin.spinRate == 1)
        // It stays turned where the fling left it: no unwinding to the start.
        #expect(simd_normalize(spin.rotation * atRelease.inverse).angle > 0.1)
    }

    @Test func lettingGoOfAStillPointerDoesntFling() {
        var spin = OrbSpin()
        spin.begin(at: [0, 0], time: 0)
        spin.move(to: [0.3, 0], time: 0.05)
        spin.end(time: 0.5)
        #expect(spin.velocity == .zero)
    }

    @Test func theSpinClockEasesBackWithoutAJump() {
        var spin = Self.flung()
        var clock = OrbClock()
        var previous: Double?
        for k in 0...300 {
            let t = 0.1 + Double(k) / 60
            spin.advance(to: t)
            clock.tick(elapsed: t, wall: { t }, spinRate: spin.spinRate)
            if let previous { #expect(clock.spinTime - previous <= 1.0 / 60 + 1e-9 && clock.spinTime >= previous) }
            previous = clock.spinTime
        }
        // Held at first, at full speed by the end.
        var held = OrbClock()
        held.tick(elapsed: 0, wall: { 0 }, spinRate: 0)
        held.tick(elapsed: 1, wall: { 1 }, spinRate: 0)
        #expect(held.spinTime == 0)
    }

    // MARK: Gestures

    @Test func aPlainDragTurnsTheOrb() {
        var g = OrbGesture()
        g.down(at: .zero, tower: nil, onBall: true)
        #expect(g.moved(to: CGPoint(x: 1, y: 1), command: false) == nil, "under the threshold, still a click")
        #expect(g.moved(to: CGPoint(x: 20, y: 0), command: false) == .turn)
        #expect(g.moved(to: CGPoint(x: 40, y: 0), command: true) == nil, "decided once")
        #expect(g.drag == .turn)
        #expect(g.up() == .turned)
    }

    /// A mouse shifts a few points between press and release: that wobble is
    /// a click, so it drops a rock, not a tiny turn.
    @Test func aClickThatWobblesAFewPointsIsStillAClick() {
        var g = OrbGesture()
        g.down(at: .zero, tower: nil, onBall: true)
        #expect(g.moved(to: CGPoint(x: 2, y: 0), command: false) == nil, "under the drag threshold")
        #expect(g.moved(to: CGPoint(x: 4, y: 3), command: false) == .turn, "5 points of wobble starts a turn")
        #expect(g.isStillAClick, "but the pointer never went past the slop")
        #expect(g.up() == .rock)
    }

    /// The same wobble on a tower wiggles it instead of turning the orb.
    @Test func aWobbleOnATowerStillWigglesIt() {
        let spot = TowerSpot(sessionID: "s", sideways: [1, 0, 0])
        var g = OrbGesture()
        g.down(at: .zero, tower: spot, onBall: true)
        _ = g.moved(to: CGPoint(x: 5, y: 0), command: false)
        #expect(g.up() == .wiggle(spot))
    }

    @Test func aDragPastTheWobbleIsNotAClick() {
        var g = OrbGesture()
        g.down(at: .zero, tower: nil, onBall: true)
        #expect(g.moved(to: CGPoint(x: 5, y: 0), command: false) == .turn, "the turn starts at once")
        #expect(g.isStillAClick)
        _ = g.moved(to: CGPoint(x: 40, y: 0), command: false)
        #expect(!g.isStillAClick)
        #expect(g.up() == .turned)
    }

    /// Out past the slop and back again is a drag, not a wobble: the wobble
    /// is how far the pointer ever got, not where it ended.
    @Test func aDragThatComesBackIsStillADrag() {
        var g = OrbGesture()
        g.down(at: .zero, tower: nil, onBall: true)
        _ = g.moved(to: CGPoint(x: 60, y: 0), command: false)
        _ = g.moved(to: CGPoint(x: 4, y: 0), command: false)
        #expect(!g.isStillAClick)
        #expect(g.up() == .turned)
    }

    @Test func aCommandDragMovesTheWindow() {
        var g = OrbGesture()
        g.down(at: .zero, tower: nil, onBall: true)
        #expect(g.moved(to: CGPoint(x: 0, y: 10), command: true) == .moveWindow)
        #expect(g.up() == .movedWindow)
    }

    @Test func aClickDropsARockAndATowerClickWiggles() {
        var g = OrbGesture()
        g.down(at: .zero, tower: nil, onBall: true)
        _ = g.moved(to: CGPoint(x: 1, y: 0), command: false)
        #expect(g.up() == .rock)
        let spot = TowerSpot(sessionID: "s", sideways: [1, 0, 0])
        g.down(at: .zero, tower: spot, onBall: true)
        #expect(g.up() == .wiggle(spot))
        // A tower standing out past the ball's disc still wiggles.
        g.down(at: .zero, tower: spot, onBall: false)
        #expect(g.up() == .wiggle(spot))
        // A drag that starts on a tower turns the orb; no wiggle.
        g.down(at: .zero, tower: spot, onBall: true)
        _ = g.moved(to: CGPoint(x: 20, y: 0), command: false)
        #expect(g.up() == .turned)
        // Off the ball and off every tower: nothing.
        g.down(at: .zero, tower: nil, onBall: false)
        #expect(g.up() == .none)
        #expect(g.up() == .none)
    }

    // MARK: The fluid as it turns

    /// Steps the theme's fluid (no raindrops, no marks) for `seconds`,
    /// feeding it `spin`'s turn each frame; returns the most energy seen.
    static func stir(_ fluid: OrbFluid, _ spin: inout OrbSpin, from: Double, seconds: Double,
                     drive: ((Double, inout OrbSpin) -> Void)? = nil) -> Double {
        var most = 0.0
        for k in 1...Int(seconds * 60) {
            let t = from + Double(k) / 60
            drive?(t, &spin)
            spin.advance(to: t)
            fluid.setTurn(acceleration: spin.acceleration, towardViewer: [0, 0, 1])
            fluid.advance(to: t, marks: [])
            most = max(most, fluid.energy)
        }
        return most
    }

    @Test(arguments: OrbTheme.all)
    func theAutomaticSpinAloneLeavesTheFluidStill(theme: OrbTheme) {
        let fluid = ClickBurstTests.dry(theme)
        var spin = OrbSpin()
        fluid.advance(to: 0, marks: [])
        #expect(Self.stir(fluid, &spin, from: 0, seconds: 10) == 0)
    }

    @Test(arguments: OrbTheme.all)
    func aFlingSloshesTheFluidBoundedlyAndItSettles(theme: OrbTheme) {
        let fluid = ClickBurstTests.dry(theme)
        fluid.advance(to: 0, marks: [])
        var spin = Self.flung(speedPerFrame: 0.2)
        let most = Self.stir(fluid, &spin, from: 0.1, seconds: 4)
        let force = ClickBurstTests.clickEnergy(theme, share: ClickRipple.share(pressure: 1, stage: 2))
        #expect(most > 0, "\(theme.name): a fling should slosh the fluid")
        #expect(most < force, "\(theme.name): a fling (\(most)) shouldn't outdo a force click (\(force))")
        _ = Self.stir(fluid, &spin, from: 4.1, seconds: 30)
        #expect(fluid.energy < most * 0.01)
    }

    @Test(arguments: OrbTheme.all)
    func wildDraggingStaysBounded(theme: OrbTheme) {
        // Shaken back and forth as hard as a hand can, for 25 s; the slowest
        // fluid (Jelly's) takes ten seconds or so to reach its steady slosh.
        let fluid = ClickBurstTests.dry(theme)
        fluid.advance(to: 0, marks: [])
        var spin = OrbSpin()
        spin.begin(at: [0, 0], time: 0)
        var early = 0.0, late = 0.0
        for k in 1...1500 {
            let t = Double(k) / 60
            spin.move(to: [0.9 * Float(sin(t * 2 * .pi * 3)), 0.5 * Float(sin(t * 2 * .pi * 2.3))], time: t)
            spin.advance(to: t)
            fluid.setTurn(acceleration: spin.acceleration, towardViewer: [0, 0, 1])
            fluid.advance(to: t, marks: [])
            if t >= 10 && t < 15 { early = max(early, fluid.energy) }
            if t >= 20 { late = max(late, fluid.energy) }
        }
        #expect(early > 0 && late.isFinite)
        #expect(late < 1.3 * early, "\(theme.name): still climbing, \(early) then \(late)")
        #expect(simd_length(spin.acceleration) <= OrbLook.spinMaxAcceleration + 1e-3)
        for h in fluid.height { #expect(h.isFinite) }
    }

    @Test func towersLagBehindATurnThenSpringBack() {
        let fluid = FluidTests.fluid()
        fluid.advance(to: 0, marks: [])
        let anchor = SIMD3<Float>(0, 0, 1)
        // Turning about +y, the front surface accelerates towards +x: the tip trails towards −x.
        fluid.setTurn(acceleration: [0, 20, 0], towardViewer: [0, 0, 1])
        fluid.advance(to: 0.15, marks: [])
        #expect(fluid.towerLag(at: anchor).x < -1e-3)
        fluid.setTurn(acceleration: .zero, towardViewer: [0, 0, 1])
        fluid.advance(to: 1.5, marks: [])
        fluid.advance(to: 3, marks: [])
        #expect(simd_length(fluid.towerLag(at: anchor)) < 1e-3)
        // However far it lags, the drawn tip leans no more than the cap.
        let mark = FluidTests.mark(.working, anchor: anchor)
        let tip = mark.shaderData(height: 0.3, speed: 0, inertia: [5, 0, 0])[1]
        #expect(acos(min(simd_dot(SIMD3(tip.x, tip.y, tip.z), anchor), 1)) <= OrbLook.towerLagMax + 0.081)
    }

    @Test func jellyLagsAndWobblesMoreAndUrchinLess() {
        let standard = OrbTheme.ferrofluid.motion, jelly = OrbTheme.jelly.motion, urchin = OrbTheme.urchin.motion
        #expect(jelly.towerLag > standard.towerLag && jelly.towerLagDamping < standard.towerLagDamping)
        #expect(urchin.slosh < standard.slosh && urchin.towerLagDamping > standard.towerLagDamping)
    }
}
