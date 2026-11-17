import Foundation
import Metal
import simd
import Testing
@testable import OrbKit

/// Anticipation: while a session waits on the user, the fluid bristles with
/// many small spikes that swarm across it, each twitching on its own, their
/// heights shaded by a drifting field. The body never shakes.
struct AnticipationTests {
    static let positions = OrbMesh.icosphereLevels(subdivisions: OrbLook.meshSubdivisions).positions

    static func mark(_ state: LiveState, id: String, waitingSince: Double? = nil, anchor: SIMD3<Float> = [0, 0, 1]) -> Mark {
        Mark(anchor: anchor, pull: 0.5, valley: 0.04, liveState: state, ended: state == .done, phase: 0.8,
             waitingSince: state == .waiting ? (waitingSince ?? 0) : nil, sessionID: id)
    }

    static func bristle(_ theme: OrbTheme) -> Bristle { Bristle(style: theme.bristle, positions: positions) }

    static func spikes(_ theme: OrbTheme, level: Float, at time: Double, marks: [Mark] = []) -> [Bristle.Spike] {
        bristle(theme).spikes(
            level: level, time: time, marks: marks, towerWidth: OrbLook.towerWidth * theme.towerWidthScale)
    }

    // MARK: The level

    @Test(arguments: OrbTheme.all)
    func nothingBristlesWithNobodyWaiting(theme: OrbTheme) {
        var a = Anticipation()
        let marks = [Self.mark(.working, id: "w"), Self.mark(.done, id: "d")]
        let bristle = Self.bristle(theme)
        for k in 0...600 {
            let t = Double(k) / 60
            a.advance(to: t, marks: marks)
            #expect(a.level == 0)
            #expect(bristle.spikes(level: a.level, time: t, marks: marks, towerWidth: OrbLook.towerWidth).isEmpty)
        }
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

    @Test func theLevelNeverPassesTheCapWithManyWaiting() {
        var a = Anticipation()
        // Six sessions, one waiting an hour.
        let marks = (0..<6).map { Self.mark(.waiting, id: "s\($0)", waitingSince: $0 == 0 ? -3600 : -10) }
        for k in 0...1200 {
            a.advance(to: Double(k) / 60, marks: marks)
            #expect(a.level <= OrbLook.anticipationMaxLevel + 1e-6)
        }
        #expect(abs(a.level - OrbLook.anticipationMaxLevel) < 1e-3)
    }

    @Test func spikesPopUpWithinAThirdOfASecondAndSinkBack() {
        var a = Anticipation()
        let bristle = Self.bristle(.ferrofluid)
        func total(_ level: Float, _ t: Double) -> Float {
            bristle.spikes(level: level, time: t, marks: [], towerWidth: OrbLook.towerWidth).reduce(0) { $0 + $1.height }
        }
        var firstWaitingFrame: Float?
        var atAThird: Float = 0
        var stillAt: [Double: Float] = [:]
        for k in 0...600 {
            let t = Double(k) / 60
            // Waiting from 1 s to 5 s.
            let marks = (1..<5).contains(t) ? [Self.mark(.waiting, id: "a", waitingSince: 1)] : [Self.mark(.working, id: "a")]
            a.advance(to: t, marks: marks)
            if t >= 1, firstWaitingFrame == nil { firstWaitingFrame = a.level }
            if abs(t - 1.3) < 1e-9 { atAThird = total(a.level, t) }
            if t < 1 || t > 9.6 { stillAt[t] = a.level }
        }
        // The same moment in full swing, to compare against.
        let full = total(1, 1.3)
        #expect((firstWaitingFrame ?? 1) < 0.25, "a pop, not a jump on the first frame: \(firstWaitingFrame ?? -1)")
        #expect(atAThird > 0.8 * full, "most of the way up 0.3 s in: \(atAThird) of \(full)")
        // Before the wait and well after it: smooth fluid.
        #expect(stillAt.values.allSatisfy { $0 == 0 })
        #expect(a.level == 0)
    }

    // MARK: The spikes

    @Test(arguments: OrbTheme.all)
    func moreAndLongerWaitsMeanTallerDenserSpikesUpToACap(theme: OrbTheme) {
        let one = Self.spikes(theme, level: 1, at: 3)
        let most = Self.spikes(theme, level: OrbLook.anticipationMaxLevel, at: 3)
        let bristle = Self.bristle(theme)
        // Thousands, all over the orb.
        #expect(one.count > 2500, "\(theme.name) should bristle with thousands of spikes: \(one.count)")
        #expect(Self.octants(one.map(\.direction)).min()! > one.count / 12, "\(theme.name): a bare patch")
        #expect(most.count > one.count, "denser")
        #expect(most.count <= bristle.sites.count)
        #expect(most.map(\.height).max()! > one.map(\.height).max()!, "taller")
        // Capped: never past the style's height at the cap.
        let cap = theme.bristle.height * OrbLook.anticipationMaxLevel
        for t in stride(from: 0.0, to: 4, by: 0.05) {
            #expect(Self.spikes(theme, level: OrbLook.anticipationMaxLevel, at: t).allSatisfy { $0.height <= cap + 1e-6 })
        }
    }

    @Test(arguments: OrbTheme.all)
    func spikesAreClearlySmallerThanTowers(theme: OrbTheme) {
        let s = theme.bristle
        #expect(s.height * OrbLook.anticipationMaxLevel < 0.55 * OrbLook.towerMinHeight, "\(theme.name) too tall")
        #expect(s.radius < 0.25 * OrbLook.towerWidth * theme.towerWidthScale, "\(theme.name) too wide")
    }

    @Test(arguments: OrbTheme.all)
    func spikesCoverTowersAndValleysButLeaveThePinClear(theme: OrbTheme) {
        let anchors: [SIMD3<Float>] = [[0, 0, 1], simd_normalize([1, 1, 0]), [0, -1, 0]]
        let marks = [Self.mark(.waiting, id: "w", anchor: anchors[0]), Self.mark(.working, id: "k", anchor: anchors[1]),
                     Self.mark(.done, id: "d", anchor: anchors[2])]
        let bristle = Self.bristle(theme)
        let width = OrbLook.towerWidth * theme.towerWidthScale
        let spikes = bristle.spikes(level: OrbLook.anticipationMaxLevel, time: 2, marks: marks, towerWidth: width)
        #expect(spikes.count > 300)
        func near(_ a: SIMD3<Float>, within reach: Float) -> Int {
            spikes.filter { acos(min(1, simd_dot($0.direction, a))) < reach }.count
        }
        // The waiting tower's tip, where its pin stands, stays clear...
        #expect(near(anchors[0], within: width * OrbLook.bristlePinClear) == 0, "\(theme.name): a spike on the pin")
        // ...but its flanks, the working tower and the done valley bristle.
        #expect(near(anchors[0], within: width * 1.35) > 0, "\(theme.name): the waiting tower's flanks are bare")
        #expect(near(anchors[1], within: width * 0.6) > 0, "\(theme.name): the working tower is bare")
        #expect(near(anchors[2], within: 0.3) > 0, "\(theme.name): the valley is bare")
    }

    static func octants(_ points: [SIMD3<Float>]) -> [Int] {
        var octants = [Int](repeating: 0, count: 8)
        for d in points { octants[(d.x > 0 ? 1 : 0) + (d.y > 0 ? 2 : 0) + (d.z > 0 ? 4 : 0)] += 1 }
        return octants
    }

    @Test func theSpikesSwarmButStayEvenlySpread() {
        var bristle = Self.bristle(.ferrofluid)
        let start = bristle.positions
        // Nobody waiting: they hold still.
        for k in 0...120 { bristle.advance(to: Double(k) / 60, level: 0) }
        #expect(bristle.positions == start)
        // Waiting: they rush round, in the rest frame (so they still turn
        // with the orb), and the same time moves nothing.
        for k in 121...420 { bristle.advance(to: Double(k) / 60, level: 1) }
        let held = bristle.positions
        bristle.advance(to: 7, level: 1)
        #expect(bristle.positions == held, "a held pose holds the swarm")
        let moved = zip(start, held).map { acos(min(1, simd_dot($0, $1))) }
        let mean = moved.reduce(0, +) / Float(moved.count)
        #expect(mean > 0.2, "in 5 s the swarm should have rushed well round: \(mean) rad on average")
        #expect(held.allSatisfy { abs(simd_length($0) - 1) < 1e-4 }, "on the surface")
        // Neighbours move together (a swarm, not noise): spikes that start
        // in neighbouring cells end up far closer than strangers do.
        func gap(_ i: Int, _ j: Int) -> Float { acos(min(1, simd_dot(held[i], held[j]))) }
        var near: Float = 0, far: Float = 0
        for i in 0..<500 {
            near += gap(i, i + 1) / 500
            let stranger: Int = (i * 7 + 911) % held.count
            far += gap(i, stranger) / 500
        }
        #expect(near < 0.25 * far, "neighbours \(near) rad apart, strangers \(far)")
        // And never bunched up or thinned out: every octant keeps its share.
        let before = Self.octants(start), after = Self.octants(held)
        for (b, a) in zip(before, after) { #expect(abs(a - b) < b / 4, "octant \(b) -> \(a)") }
        // Long waits too: a minute in, still spread.
        for k in 421...(60 * 60) { bristle.advance(to: Double(k) / 60, level: OrbLook.anticipationMaxLevel) }
        #expect(Self.octants(bristle.positions).min()! > bristle.sites.count / 12)
    }

    @Test func heightsShadeAcrossTheOrbAndDrift() {
        // A gradient of heights, not spike-or-no-spike: the field spans its
        // range across the orb, smoothly, and moves on over time.
        let bristle = Self.bristle(.ferrofluid)
        let samples = bristle.sites.map(\.home)
        let now = samples.map { bristle.field($0, at: 3) }
        #expect(now.min()! < 0.5 && now.max()! > 0.9)
        #expect(now.allSatisfy { $0 >= OrbLook.bristleFieldFloor - 1e-6 && $0 <= 1 + 1e-6 })
        let middling = now.filter { $0 > 0.5 && $0 < 0.85 }.count
        #expect(middling > samples.count / 5, "plenty in between: \(middling) of \(samples.count)")
        // Smooth: neighbours a hair apart differ only a little.
        let p = samples[17], q = simd_normalize(p + SIMD3<Float>(0.01, 0, 0))
        #expect(abs(bristle.field(p, at: 3) - bristle.field(q, at: 3)) < 0.1)
        let later = samples.map { bristle.field($0, at: 6) }
        let changed = zip(now, later).filter { abs($0 - $1) > 0.15 }.count
        #expect(changed > samples.count / 5, "the field drifts")
    }

    @Test func eachSpikeTwitchesOnItsOwn() {
        // Quick, irregular twitches per spike, never one shared wave.
        let bristle = Self.bristle(.ferrofluid)
        let sample = Array(bristle.sites.prefix(40))
        let times = stride(from: 0.0, to: 3, by: 1.0 / 60).map { $0 }
        let series = sample.map { site in times.map { bristle.twitch(site, at: $0) } }
        for s in series {
            // Each one moves, and moves often: many direction changes in 3 s
            // (counted across the holds between snaps).
            #expect(s.max()! - s.min()! > 0.3)
            var turns = 0
            var heading: Float = 0
            for i in 1..<s.count {
                let step = s[i] - s[i - 1]
                guard abs(step) > 1e-6 else { continue }
                if heading != 0, (step > 0) != (heading > 0) { turns += 1 }
                heading = step
            }
            #expect(turns >= 8, "a spike should twitch several times a second: \(turns) turns")
        }
        func correlation(_ a: [Float], _ b: [Float]) -> Float {
            let ma = a.reduce(0, +) / Float(a.count), mb = b.reduce(0, +) / Float(b.count)
            var ab: Float = 0, aa: Float = 0, bb: Float = 0
            for i in a.indices { ab += (a[i] - ma) * (b[i] - mb); aa += (a[i] - ma) * (a[i] - ma); bb += (b[i] - mb) * (b[i] - mb) }
            return ab / max((aa * bb).squareRoot(), 1e-9)
        }
        var sum: Float = 0
        var pairs = 0
        for i in series.indices { for j in series.indices where j > i { sum += correlation(series[i], series[j]); pairs += 1 } }
        #expect(abs(sum / Float(pairs)) < 0.15, "spikes should move independently: mean correlation \(sum / Float(pairs))")
    }

    @Test func aHeldPoseHoldsItsSpikes() {
        // On twos (Cel), the same clock time draws the same spikes.
        let bristle = Self.bristle(.cel)
        let a = bristle.spikes(level: 1.2, time: 2, marks: [], towerWidth: OrbLook.towerWidth)
        let b = bristle.spikes(level: 1.2, time: 2, marks: [], towerWidth: OrbLook.towerWidth)
        #expect(a == b)
        #expect(a != bristle.spikes(level: 1.2, time: 2 + 1.0 / 12, marks: [], towerWidth: OrbLook.towerWidth))
    }

    @Test func eachThemeBristlesItsOwnWay() {
        let ferro = OrbTheme.ferrofluid.bristle
        #expect(OrbTheme.ferrofluid.bristle.roundness == 0 && OrbTheme.navy.bristle.roundness == 0, "sharp")
        #expect(OrbTheme.navy.bristle.power >= ferro.power, "Navy as sharp or sharper")
        #expect(OrbTheme.cel.bristle.inkWidth > 0, "Cel inks its spikes")
        #expect(OrbTheme.all.filter { $0.id != "cel" }.allSatisfy { $0.bristle.inkWidth == 0 })
        #expect(OrbTheme.jelly.bristle.roundness > 0.5 && OrbTheme.jelly.bristle.roundness > ferro.roundness, "Jelly's are round-tipped")
        #expect(OrbTheme.jelly.bristle.snap > ferro.snap && OrbTheme.jelly.bristle.rate < ferro.rate, "and squishy")
        #expect(OrbTheme.urchin.bristle.radius < ferro.radius && OrbTheme.urchin.bristle.rate < ferro.rate,
                "Sea urchin's are fine and slow")
        #expect(OrbTheme.jelly.bristle.swarm < ferro.swarm && OrbTheme.urchin.bristle.swarm < OrbTheme.jelly.bristle.swarm,
                "Jelly drifts lazily, Sea urchin slower still")
    }

    // MARK: Drawn

    @Test(arguments: OrbTheme.all)
    @MainActor
    func theRendererBristlesOnlyWhileSomeoneWaits(theme: OrbTheme) throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme)
        let anchor = OrbRenderer.objectDirection(forView: [0.5, 0.4, 0.77], time: 0)
        func frames(_ state: LiveState) throws -> [UInt8] {
            renderer.marks = [Self.mark(state, id: "s", waitingSince: 0, anchor: anchor)]
            var last: MTLTexture?
            for k in 0...30 { last = try renderer.renderOffscreen(width: 96, height: 96, time: 1 + Double(k) / 60) }
            var bytes = [UInt8](repeating: 0, count: 96 * 96 * 4)
            last!.getBytes(&bytes, bytesPerRow: 96 * 4, from: MTLRegionMake2D(0, 0, 96, 96), mipmapLevel: 0)
            return bytes
        }
        let calm = try frames(.working)
        #expect(renderer.spikeCount == 0)
        #expect(renderer.anticipation.level == 0)
        let waiting = try frames(.waiting)
        #expect(renderer.spikeCount > 300, "\(theme.name): \(renderer.spikeCount) spikes")
        #expect(calm != waiting)
        // The body didn't move: the core's middle is still drawn the same way
        // (opaque, or Jelly's see-through), and the corners stay clear.
        #expect(waiting[3] == 0)
    }
}
