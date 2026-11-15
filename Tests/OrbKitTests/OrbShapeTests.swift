import Testing
import simd
@testable import OrbKit

/// The organic look's fixed randomness: spikes sit off any lattice but never
/// stack, and their sizes, leans and wobbles stay in the ranges the shader
/// and `OrbGeometry.maxRadius` assume.
struct OrbShapeTests {
    @Test func spikeDirectionsAreDeterministic() {
        let a = OrbMesh.spikeDirections(count: OrbLook.spikeCount)
        let b = OrbMesh.spikeDirections(count: OrbLook.spikeCount)
        #expect(a == b)
        #expect(a.count == OrbLook.spikeCount)
    }

    @Test func spikeDirectionsKeepTheirMinimumSeparation() {
        let directions = OrbMesh.spikeDirections(count: OrbLook.spikeCount)
        let maxDot = cos(OrbLook.spikeMinSeparation)
        for i in directions.indices {
            for j in directions.indices where j > i {
                #expect(simd_dot(directions[i], directions[j]) < maxDot, "spikes \(i) and \(j) are too close")
            }
        }
    }

    @Test func spikeDirectionsAreJitteredOffTheSpiral() {
        // With no jitter they'd sit exactly on the Fibonacci spiral.
        let spiral = OrbMesh.spikeDirections(count: OrbLook.spikeCount, jitter: 0)
        let jittered = OrbMesh.spikeDirections(count: OrbLook.spikeCount)
        let moved = zip(spiral, jittered).filter { simd_dot($0, $1) < cos(Float(0.05)) }.count
        #expect(moved > OrbLook.spikeCount / 2, "only \(moved) spikes moved off the spiral")
    }

    @Test func spikeSizesVaryWithinTheirRanges() {
        let spikes = SpikeBase.make(count: OrbLook.spikeCount)
        let heights = spikes.map(\.heightScale), widths = spikes.map(\.widthScale)
        for h in heights { #expect(abs(h - 1) <= OrbLook.spikeHeightVariation + 1e-5) }
        for w in widths { #expect(abs(w - 1) <= OrbLook.spikeWidthVariation + 1e-5) }
        // Actually varied, not all the same.
        #expect(heights.max()! - heights.min()! > OrbLook.spikeHeightVariation)
        #expect(widths.max()! - widths.min()! > OrbLook.spikeWidthVariation)
    }

    @Test(arguments: [0.0, 1.7, 42.0, 3599.5])
    func tipsBendWithoutSplittingOff(time: Double) {
        // A tip leaning more than half its own width off the body would read
        // as a second point instead of a bend.
        let narrowestTip = OrbLook.spikeWidth * OrbLook.spikeTipNarrowness
            * (1 - OrbLook.spikeWidthVariation) * (1 - OrbLook.spikeWidthBreath)
        for spike in SpikeBase.make(count: OrbLook.spikeCount) {
            let state = spike.state(at: time)
            let body = SIMD3<Float>(state.body.x, state.body.y, state.body.z)
            let tip = SIMD3<Float>(state.tip.x, state.tip.y, state.tip.z)
            let bend = acos(min(simd_dot(body, tip), 1))
            #expect(bend <= narrowestTip / 2, "tip bends \(bend) rad")
            #expect(state.body.w >= 0)
            #expect(state.body.w <= (1 + OrbLook.spikeHeightVariation) * (1 + OrbLook.spikeBounceLimit) + 1e-4)
        }
    }

    @Test(arguments: [0.0, 17.0, 3600.0])
    func shapeDataFitsInSetVertexBytes(time: Double) {
        let shape = OrbRenderer.shapeData(spikes: SpikeBase.make(count: OrbLook.spikeCount), time: time)
        #expect(shape.data.count == OrbLook.spikeCount * 2 + shape.dropCount * 2)
        #expect(shape.dropCount <= Drop.maxAlive)
        let worst = (OrbLook.spikeCount * 2 + Drop.maxAlive * 2) * MemoryLayout<SIMD4<Float>>.stride
        #expect(worst < 4096)
    }

    @Test func wavePhaseStaysInRangeAndNeverJumps() {
        let speed = OrbLook.flankRingSpeed, length = OrbLook.flankRingLength
        // A week in: still in 0..<2π, and one frame later it has moved a frame's worth.
        let week = 7 * 86_400.0
        let a = OrbRenderer.wavePhase(time: week, speed: speed, length: length)
        let b = OrbRenderer.wavePhase(time: week + 1.0 / 30, speed: speed, length: length)
        #expect((0..<(2 * .pi)).contains(a))
        var step = b - a
        if step < 0 { step += 2 * .pi }
        let expected = 2 * Float.pi * speed / length / 30
        #expect(abs(step - expected) < 1e-3)
    }
}
