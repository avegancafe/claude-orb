import simd
import Testing
@testable import OrbKit

/// Sea urchin's bubbles: released from working towers' feet, rising under
/// buoyancy against drag, wobbling, fixed by time alone.
struct BubbleTests {
    static var bubbles: Bubbles {
        guard case .urchin(let urchin) = OrbTheme.urchin.shading else { fatalError("Sea urchin isn't an urchin") }
        return urchin.bubbles
    }

    static let model = OrbRenderer.modelMatrix(spinTime: 0)
    static let projection = OrbRenderer.uniforms(time: 0, aspect: 1).projection

    /// A mark facing the viewer at spin time 0.
    static func mark(_ state: LiveState, id: String = "s") -> Mark {
        let anchor = OrbRenderer.objectDirection(forView: [0.1, -0.2, 0.97], time: 0)
        return Mark(anchor: anchor, pull: 0.3, valley: 0.05, liveState: state, phase: 1, sessionID: id)
    }

    static func at(_ time: Double, _ marks: [Mark]) -> [Bubbles.Bubble] {
        bubbles.bubbles(marks: marks, at: time, model: model, projection: projection, aspect: 1)
    }

    @Test func onlyWorkingTowersReleaseBubbles() {
        #expect(!Self.at(100, [Self.mark(.working)]).isEmpty)
        #expect(Self.at(100, [Self.mark(.waiting)]).isEmpty)
        #expect(Self.at(100, [Self.mark(.done)]).isEmpty)
    }

    @Test func aFootOnTheFarSideReleasesNone() {
        var far = Self.mark(.working)
        far.anchor = -far.anchor
        #expect(Self.at(100, [far]).isEmpty)
    }

    @Test func bubblesAreFixedByTime() {
        #expect(Self.at(100, [Self.mark(.working)]) == Self.at(100, [Self.mark(.working)]))
        #expect(Self.at(100, [Self.mark(.working, id: "a")]) != Self.at(100, [Self.mark(.working, id: "b")]))
    }

    @Test func buoyancyAgainstDragSpeedsUpThenLevelsOff() {
        let b = Self.bubbles
        let dt: Float = 0.05
        func speed(_ t: Float) -> Float { (b.rise(age: t + dt) - b.rise(age: t)) / dt }
        #expect(b.rise(age: 0) == 0)
        #expect(speed(0) < speed(0.3) && speed(0.3) < speed(1))
        #expect(abs(speed(4) - b.terminalSpeed) < 0.02 * b.terminalSpeed)
    }

    @Test func aBubbleRisesWobblesAndGrows() throws {
        // Follow the oldest bubble alive at t across a short while.
        let marks = [Self.mark(.working)]
        let t = 200.0
        let first = try #require(Self.at(t, marks).last)
        let later = try #require(Self.at(t + 0.5, marks).first { abs($0.age - (first.age + 0.5)) < 1e-6 })
        #expect(later.centre.y < first.centre.y, "it should rise (y runs down)")
        #expect(later.radius > first.radius)
        // The wobble stays within its amplitude of the foot.
        let foot = try #require(Self.at(t, marks).min { $0.age < $1.age })
        for bubble in Self.at(t, marks) {
            #expect(abs(bubble.centre.x - foot.centre.x) <= 2 * Self.bubbles.wobble + 1e-5)
        }
    }

    @Test func neverMoreThanTheShaderDraws() {
        let marks = (0..<12).map { Self.mark(.working, id: "s\($0)") }
        #expect(Self.at(300, marks).count <= Bubbles.maxDrawn)
    }
}
