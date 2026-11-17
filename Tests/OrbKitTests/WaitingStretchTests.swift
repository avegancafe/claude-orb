import Foundation
import simd
import Testing
@testable import OrbKit

/// While its session waits, a tower stretches to about 1.6× the height it
/// would otherwise have, easing up and back, and always fits the view.
struct WaitingStretchTests {
    static func mark(_ state: LiveState, pull: Float = 0.3, since: Double = 0) -> Mark {
        Mark(anchor: FluidTests.anchor, pull: pull, valley: 0.04, liveState: state, ended: false, phase: 0.8,
             waitingSince: state == .waiting ? since : nil, sessionID: "a")
    }

    /// The tower's mean height over `from...to`, stepped a frame at a time.
    static func meanHeight(_ fluid: OrbFluid, _ mark: Mark, from: Double, to: Double) -> Float {
        var sum: Float = 0, n: Float = 0
        for t in stride(from: from, through: to, by: 1.0 / 60) {
            fluid.advance(to: t, marks: [mark])
            sum += fluid.towerHeight("a")
            n += 1
        }
        return sum / n
    }

    @Test func aWaitingTowerStandsAbout1_6TimesAsTall() {
        let done = Self.meanHeight(FluidTests.fluid(), Self.mark(.done), from: 0, to: 8)
        let waiting = Self.meanHeight(FluidTests.fluid(), Self.mark(.waiting), from: 0, to: 8)
        #expect(abs(waiting / done - OrbLook.waitingStretch) < 0.05, "\(waiting) / \(done)")
        #expect(abs(OrbLook.waitingStretch - 1.6) < 1e-6)
    }

    @Test func aWaitingTowerIsTallFromTheStart() {
        // The fluid starts at rest with every tower already where it belongs:
        // a session waiting at launch (or in a snapshot) stands tall at once.
        let fluid = FluidTests.fluid()
        let mark = Self.mark(.waiting)
        fluid.advance(to: 3, marks: [mark])
        #expect(abs(fluid.towerHeight("a") - mark.target(at: 3) * OrbLook.waitingStretch) < 1e-4)
    }

    @Test func itEasesUpAndBackWithoutJumping() {
        let fluid = FluidTests.fluid()
        let before = Self.meanHeight(fluid, Self.mark(.done), from: 0, to: 5)
        var last = fluid.towerHeight("a")
        var biggestStep: Float = 0
        func run(_ mark: Mark, from: Double, to: Double) -> [Float] {
            var heights: [Float] = []
            for t in stride(from: from, through: to, by: 1.0 / 60) {
                fluid.advance(to: t, marks: [mark])
                let h = fluid.towerHeight("a")
                biggestStep = max(biggestStep, abs(h - last))
                last = h
                heights.append(h)
            }
            return heights
        }
        // The wait starts: it rises over a moment, not in a frame.
        let rising = run(Self.mark(.waiting, since: 5), from: 5 + 1.0 / 60, to: 11)
        #expect(rising[3] < before * 1.2, "eased, not snapped up")
        let tall = rising.suffix(120).reduce(0, +) / 120
        #expect(abs(tall / before - OrbLook.waitingStretch) < 0.08, "\(tall) vs \(before)")
        // It ends: back down to where it was.
        let falling = run(Self.mark(.done), from: 11 + 1.0 / 60, to: 18)
        #expect(falling[3] > tall * 0.9, "eased, not snapped down")
        let after = falling.suffix(120).reduce(0, +) / 120
        #expect(abs(after / before - 1) < 0.05, "\(after) vs \(before)")
        #expect(biggestStep < 0.02, "a frame moved it \(biggestStep)")
    }

    @Test func theTallestWaitingTowerIsntSquashedAndFitsTheView() {
        // At the strongest pull the stretch still reads: the soft cap only
        // trims it a little.
        let fluid = FluidTests.fluid()
        let mark = Self.mark(.waiting, pull: OrbLook.towerMaxHeight)
        let tall = Self.meanHeight(fluid, mark, from: 0, to: 6)
        #expect(tall > OrbLook.towerMaxHeight * 1.5, "\(tall)")
        // However it bounces, it stays under the cap the view is sized for.
        let yanked = Mark(anchor: FluidTests.anchor, pull: OrbLook.towerMaxHeight, valley: OrbLook.valleyMaxHeight,
                          liveState: .waiting, ended: false, phase: 0.8,
                          questionTimes: stride(from: 6.0, through: 20, by: 0.7).map { $0 }, waitingSince: 0,
                          sessionID: "a")
        var highest: Float = 0
        for t in stride(from: 6.0, through: 20, by: 1.0 / 60) {
            fluid.advance(to: t, marks: [yanked])
            highest = max(highest, fluid.towerHeight("a"))
        }
        let cap = OrbLook.towerHeightLimit(stretch: OrbLook.waitingStretch)
        #expect(highest <= cap)
        // The tip, the surface's swell (waves or the droplet's) and the
        // tallest spike on top, the droplet's body shift and the ink fit
        // inside the view: the projection maps `maxRadius` to `viewFill` of
        // the half-width, whatever the window's size.
        let spike = (OrbTheme.all.map(\.bristle.height).max() ?? 0) * OrbLook.anticipationMaxLevel
        let swell = max(OrbLook.waveMaxHeight, OrbLook.dropletMaxHeight)
        let reach = 1 + OrbLook.valleyMaxHeight + cap + swell + spike + OrbLook.dropletMaxOffset
        #expect(reach <= OrbGeometry.maxRadius)
        #expect(OrbGeometry.maxRadius * OrbGeometry.projectionScale <= 1)
    }

    @Test func theCapEasesWithTheStretch() {
        let low = OrbLook.towerHeightLimit(stretch: 1)
        let high = OrbLook.towerHeightLimit(stretch: OrbLook.waitingStretch)
        #expect(low == OrbLook.towerMaxHeight * (1 + OrbLook.towerOvershootLimit))
        #expect(high > OrbLook.towerMaxHeight * OrbLook.waitingStretch)
        var previous = low
        for k in 1...20 {
            let s = 1 + (OrbLook.waitingStretch - 1) * Float(k) / 20
            let cap = OrbLook.towerHeightLimit(stretch: s)
            #expect(cap >= previous && cap - previous < 0.05)
            previous = cap
        }
    }
}
