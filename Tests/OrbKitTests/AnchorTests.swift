import Testing
import simd
@testable import OrbKit

struct AnchorTests {
    @Test func theSameSessionIDGivesTheSameAnchor() {
        let existing = [SIMD3<Double>(0, 0, 1)]
        #expect(Anchor.pick(for: "1a2b3c4d-5e6f", avoiding: existing)
            == Anchor.pick(for: "1a2b3c4d-5e6f", avoiding: existing))
        #expect(Anchor.pick(for: "1a2b3c4d-5e6f", avoiding: [])
            != Anchor.pick(for: "9f8e7d6c-5b4a", avoiding: []))
    }

    /// Pins the anchor to a value, so it can't drift between launches (as it
    /// would if the seed came from `Hasher`, which is seeded per process).
    @Test func anchorsAreStableAcrossLaunches() {
        #expect(StableHash.fnv1a64("") == 0xcbf2_9ce4_8422_2325)
        #expect(StableHash.fnv1a64("a") == 0xaf63_dc4c_8601_ec8c)
        let anchor = Anchor.pick(for: "1a2b3c4d-5e6f", avoiding: [])
        let golden = AnchorTests.golden
        #expect(simd_distance(anchor, golden) < 1e-9, "anchor is \(anchor)")
    }

    static let golden = SIMD3<Double>(-0.3108914282920193, -0.9118353401844896, 0.2681470346753516)

    @Test func anchorsAreUnitVectors() {
        for i in 0..<20 {
            #expect(abs(simd_length(Anchor.pick(for: "session-\(i)", avoiding: [])) - 1) < 1e-9)
        }
    }

    @Test func thirtyAnchorsKeepTheirDistance() {
        var anchors: [SIMD3<Double>] = []
        for i in 0..<30 {
            anchors.append(Anchor.pick(for: "session-\(i)", avoiding: anchors))
        }
        var closest = 180.0
        for i in anchors.indices {
            for j in anchors.indices where j > i {
                closest = min(closest, Anchor.degrees(between: anchors[i], anchors[j]))
            }
        }
        #expect(closest >= Anchor.minimumSeparationDegrees, "closest pair is \(closest)°")
    }

    @Test func aCrowdedOrbStillGivesAnAnchor() {
        var anchors: [SIMD3<Double>] = []
        for i in 0..<80 {
            anchors.append(Anchor.pick(for: "crowd-\(i)", avoiding: anchors))
        }
        #expect(anchors.count == 80)
        #expect(anchors.allSatisfy { abs(simd_length($0) - 1) < 1e-9 })
    }

    @Test func anchorsSpreadOverTheWholeSphere() {
        // Not all in one hemisphere: a crude check that it looks random.
        let anchors = (0..<40).map { Anchor.pick(for: "spread-\($0)", avoiding: []) }
        #expect(anchors.contains { $0.z > 0.3 })
        #expect(anchors.contains { $0.z < -0.3 })
        #expect(anchors.contains { $0.x > 0.3 })
        #expect(anchors.contains { $0.x < -0.3 })
    }
}
