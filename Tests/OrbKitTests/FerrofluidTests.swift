import simd
import Testing
@testable import OrbKit

/// The ferrofluid physics: springy spikes kicked at irregular times, and drop
/// rings spreading over the surface.
struct FerrofluidTests {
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

    // MARK: Spikes

    @Test func spikesBounceOutOfStep() {
        let spikes = SpikeBase.make(count: OrbLook.spikeCount)
        let times = stride(from: 0.0, to: 20, by: 1.0 / 30)
        let a = times.map { spikes[0].state(at: $0).body.w }
        let b = times.map { spikes[1].state(at: $0).body.w }
        // Each one moves...
        #expect(a.max()! - a.min()! > 0.05)
        #expect(b.max()! - b.min()! > 0.05)
        // ...on its own rhythm.
        #expect(zip(a, b).contains { abs($0 - $1) > 0.1 })
        #expect(spikes[0].spring != spikes[1].spring)
    }

    @Test func aPassingRingKicksASpike() throws {
        let spike = try #require(SpikeBase.make(count: OrbLook.spikeCount).first)
        // A drop landing 0.3 rad from the spike: its ring arrives after 0.3 / speed seconds.
        let helper: SIMD3<Float> = abs(spike.direction.y) < 0.99 ? [0, 1, 0] : [1, 0, 0]
        let side = simd_normalize(simd_cross(spike.direction, helper))
        let centre = simd_normalize(spike.direction * cos(0.3) + side * sin(0.3))
        let drop = Drop(centre: centre, time: 1000)
        let arrival = 1000 + 0.3 / Double(OrbLook.dropSpeed)
        let before = spike.recentKicks(at: arrival - 0.01, drops: [drop])
        let after = spike.recentKicks(at: arrival + 0.01, drops: [drop])
        #expect(after.count == before.count + 1)
        let ringKick = try #require(after.first { abs($0.time - arrival) < 1e-3 })
        #expect(ringKick.strength > 0)
    }

    // MARK: Drops

    @Test func dropsAreFixedAndOnlyLiveForTheirLifetime() {
        let a = Drop.alive(at: 500)
        #expect(a == Drop.alive(at: 500))
        #expect(!a.isEmpty)
        #expect(a.count <= Drop.maxAlive)
        for drop in a {
            #expect(drop.age(at: 500) >= 0 && drop.age(at: 500) < OrbLook.dropLifetime)
            #expect(abs(simd_length(drop.centre) - 1) < 1e-5)
        }
    }

    @Test func ringsRiseInSpreadAndFadeOut() {
        #expect(Drop.amplitude(age: -0.1) == 0)
        #expect(Drop.amplitude(age: 0) == 0)
        #expect(Drop.amplitude(age: OrbLook.dropLifetime) == 0)
        #expect(Drop.amplitude(age: OrbLook.dropEaseIn) > Drop.amplitude(age: OrbLook.dropEaseIn / 4))
        #expect(Drop.amplitude(age: 6) < Drop.amplitude(age: 2))
        #expect(Drop.radius(age: 4) > Drop.radius(age: 1))
        #expect(Drop.width(age: 4) > Drop.width(age: 1))
    }
}
