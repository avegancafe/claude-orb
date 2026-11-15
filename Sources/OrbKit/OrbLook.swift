import CoreGraphics
import simd

/// How the orb looks and moves.
///
/// PLACEHOLDERS: every value here is a first guess so the walking skeleton has
/// something to draw. The open ticket "How does the orb look and move?" will
/// tune them. Keep them together in this one place so that tuning is a
/// one-file change.
public enum OrbLook {
    // MARK: Spikes (liquid, ferrofluid-like)

    /// How many spikes stick out of the orb.
    public static let spikeCount = 42
    /// Average spike length, as a fraction of the orb's core radius.
    public static let spikeHeight: Float = 0.66
    /// Angular radius of a spike's soft body on the core sphere, in radians.
    /// Bodies overlap and sum, so neighbouring spikes melt into each other.
    public static let spikeWidth: Float = 0.34
    /// The tip's width as a fraction of the body's. Smaller is sharper, but
    /// the tip always stays rounded.
    public static let spikeTipNarrowness: Float = 0.38
    /// How much of a spike's height is the narrow tip rather than the soft body.
    public static let spikeTipShare: Float = 0.5
    /// How much each spike swells and shrinks over time, as a fraction of its height.
    public static let spikePulse: Float = 0.3
    /// How far each spike sways around its base direction, in radians.
    public static let spikeSway: Float = 0.07
    /// How fast spikes swell and sway.
    public static let spikeMotionSpeed: Float = 0.45

    // Breaking the regularity, so the orb looks grown rather than machined.

    /// How far each spike's direction is pushed off its even spiral spot, in
    /// radians (per axis, before normalizing).
    public static let spikeJitter: Float = 0.3
    /// The closest two spike directions may sit, in radians. Summed bodies that
    /// land closer would stack into one double-tall spike.
    public static let spikeMinSeparation: Float = 0.36
    /// Each spike's fixed height is the average times 1 ± this.
    public static let spikeHeightVariation: Float = 0.3
    /// Each spike's fixed width is the average times 1 ± this.
    public static let spikeWidthVariation: Float = 0.22
    /// How much each spike's width breathes over time, as a fraction of its width.
    public static let spikeWidthBreath: Float = 0.1
    /// How far each tip leans off its body for good, in radians. Keep the lean
    /// plus the wobble under half a tip's width, or a tip splits off as a
    /// second point.
    public static let spikeTipLean: Float = 0.025
    /// How far each tip wobbles around its lean over time, in radians per axis.
    public static let spikeTipWobble: Float = 0.012

    // MARK: Material (one semi-matte orange)

    /// The orb's only colour, a semi-matte orange (non-linear RGB, 0...1).
    public static let color = SIMD3<Float>(0.95, 0.50, 0.16)
    /// 0 is glossy, 1 is fully matte. Drives the specular highlight's spread.
    public static let roughness: Float = 0.65
    /// Strength of the soft specular highlight.
    public static let specularStrength: Float = 0.18
    /// Share of the lighting that comes from the soft ambient fill.
    public static let ambient: Float = 0.35
    /// Direction the key light comes from (towards the light), upper-left and
    /// in front. Kept off the view axis so the highlight never sits dead centre.
    public static let lightDirection = SIMD3<Float>(-0.5, 0.6, 0.65)

    // MARK: Motion

    /// Constant spin around the orb's own axis, in radians per second.
    public static let rotationSpeed: Float = 0.25
    /// How far the spin axis leans towards the viewer, in radians.
    public static let axisTilt: Float = 0.35
    /// Warble height, as a fraction of the core radius: the big slow blobs.
    public static let warbleAmplitude: Float = 0.07
    /// How fast the warble churns.
    public static let warbleSpeed: Float = 0.45
    /// Size of the warble's blobs: higher means smaller, busier blobs.
    public static let warbleScale: Float = 1.6
    /// Noise layers stacked into the warble, each finer and faster than the last.
    public static let warbleOctaves = 3
    /// How much finer each warble layer is than the one before.
    public static let warbleLacunarity: Float = 2.0
    /// How much weaker each warble layer is than the one before. Raise it for
    /// more fine ripple on the core.
    public static let warbleGain: Float = 0.6
    /// How much faster each warble layer churns than the one before.
    public static let warbleOctaveSpeedup: Float = 1.5
    /// How strongly the warble's coordinates are pushed around by more noise
    /// (domain warping), so it folds and gurgles instead of sliding.
    public static let warbleWarp: Float = 0.9

    // Ripples on the spike flanks. Flanks run almost straight out, so pushing
    // the surface outwards barely shows there; these move it sideways instead.

    /// How far the warble drags spikes sideways, in radians, so their outlines wobble.
    public static let flankWarp: Float = 0.025
    /// How much rings of bulge running up each spike change its width, as a fraction.
    public static let flankRingAmount: Float = 0.08
    /// How far down a spike the flank rings reach, in body widths from its axis.
    /// Larger lets them run down onto the core around the spike's foot.
    public static let flankRingReach: Float = 0.82
    /// Distance between flank rings, in radians of angle from the spike's axis.
    public static let flankRingLength: Float = 0.17
    /// How fast flank rings climb towards the tip, in radians per second.
    public static let flankRingSpeed: Float = 0.05

    // Travelling waves: slow rings spreading across the whole surface from a
    // few drifting sources, like ripples on a liquid.

    /// Wave height, as a fraction of the core radius.
    public static let waveAmplitude: Float = 0.04
    /// Distance between wave crests, in radians across the surface.
    public static let waveLength: Float = 0.34
    /// How fast the crests travel, in radians per second.
    public static let waveSpeed: Float = 0.12
    /// How many points the waves spread from. At most `maxWaveSources`.
    public static let waveSourceCount = 3
    /// How fast the wave sources wander over the orb, in radians per second.
    public static let waveSourceDrift: Float = 0.05

    // MARK: Marks (peaks, valleys and erosion at session anchors)

    // PROVISIONAL: "How do sessions shape the terrain?"
    // Every value in this section is a placeholder until that decision is settled.

    /// Most sessions whose marks are drawn at once: the most recently active ones.
    public static let maxMarks = 64
    /// The tallest a peak gets, as a fraction of the core radius. Kept below
    /// the tallest spike, so marks never push the orb past its view.
    public static let peakMaxHeight: Float = 0.6
    /// Questions it takes a peak to reach about 63% of its full height. Each
    /// later question adds less.
    public static let peakGrowthQuestions: Float = 3
    /// Angular radius of a peak, in radians. Narrow, so it reads as a point.
    public static let peakWidth: Float = 0.09
    /// Valley depth per e-fold of work minutes: depth = this × ln(1 + minutes).
    public static let valleyDepthPerLogMinute: Float = 0.05
    /// The deepest a valley gets, as a fraction of the core radius.
    public static let valleyMaxDepth: Float = 0.2
    /// Angular radius of a valley, in radians. Wider than a peak, which sits
    /// in its centre.
    public static let valleyWidth: Float = 0.36
    /// How much a mark clears the spikes out of its valley, 0...1, scaled by
    /// how big the mark is. Keeps peaks distinct from the decorative spikes.
    public static let markSpikeClearing: Float = 1
    /// Time for erosion to halve a mark, in seconds.
    public static let erosionHalfLife: Double = 3 * 24 * 3600
    /// Marks eroded below this fraction of their full size aren't drawn.
    public static let markFadeThreshold: Float = 0.01

    /// Waiting: how much a peak's height jitters, as a fraction of its height.
    public static let peakTwitchHeight: Float = 0.14
    /// Waiting: how far a peak's tip jerks sideways, in radians.
    public static let peakTwitchLean: Float = 0.02
    /// Waiting: how fast the twitch jitters, in radians per second. Quick on purpose.
    public static let peakTwitchSpeed: Float = 9
    /// Waiting: how often twitches come in bursts, in radians per second.
    public static let peakTwitchBurstRate: Float = 0.9

    /// Working: height of the rings rippling across a valley, as a fraction of the core radius.
    public static let valleyRippleAmplitude: Float = 0.014
    /// Working: distance between the valley's ripple rings, in radians.
    public static let valleyRippleLength: Float = 0.1
    /// Working: how fast the rings spread outwards, in radians per second.
    public static let valleyRippleSpeed: Float = 0.06

    // MARK: Rendering budget

    /// Icosphere subdivision level. 6 gives about 41k vertices, enough for
    /// spike tips to read as points.
    public static let meshSubdivisions = 6
    /// Frame rate of the always-on animation. Low on purpose: the orb runs all
    /// day on laptops.
    public static let framesPerSecond = 30
    /// Upper bound on `waveSourceCount`, so the per-frame data stays small.
    public static let maxWaveSources = 4
}

/// Where the orb sits inside its square view. Shared by the projection and the
/// click hit-test so the two always agree, at every size preset.
public enum OrbGeometry {
    /// Fraction of the view's half-width that the farthest spike tip reaches.
    public static let viewFill: Float = 0.94
    /// How far out from the core the clickable disc reaches, as a fraction of
    /// the spike length. Spikes are thin, so their outer part passes clicks
    /// through.
    public static let hitSpikeFraction: Float = 0.08

    /// The farthest any surface point can get from the centre, in object units
    /// (the core sphere has radius 1). Noise can overshoot its nominal range a
    /// little, hence the 1.5.
    public static var maxRadius: Float {
        let tallestSpike = OrbLook.spikeHeight * (1 + OrbLook.spikeHeightVariation) * (1 + OrbLook.spikePulse)
        var warbleLayers: Float = 0, layer: Float = 1
        for _ in 0..<OrbLook.warbleOctaves {
            warbleLayers += layer
            layer *= OrbLook.warbleGain
        }
        // Crests from different sources rarely line up, so two crests' worth.
        let waves = OrbLook.waveAmplitude * Float(min(OrbLook.waveSourceCount, 2))
        // Marks clear the spikes around them and peaks stay below the tallest
        // spike, so only a working valley's ripple can add height.
        let peak = OrbLook.peakMaxHeight * (1 + OrbLook.peakTwitchHeight)
        let terrain = max(tallestSpike, peak) + OrbLook.valleyRippleAmplitude
        return 1 + terrain + OrbLook.warbleAmplitude * warbleLayers * 1.5 + waves
    }

    /// Normalized-device units per object unit.
    public static var projectionScale: Float { viewFill / maxRadius }

    /// Radius of the clickable disc, in the same units as `viewSide`.
    public static func hitRadius(viewSide: CGFloat) -> CGFloat {
        let objectRadius = 1 + OrbLook.spikeHeight * hitSpikeFraction
        return viewSide / 2 * CGFloat(projectionScale * objectRadius)
    }

    /// Whether a point in view coordinates (origin bottom-left) lands on the ball.
    public static func isOnBall(_ point: CGPoint, viewSize: CGSize) -> Bool {
        let side = min(viewSize.width, viewSize.height)
        let dx = point.x - viewSize.width / 2
        let dy = point.y - viewSize.height / 2
        let r = hitRadius(viewSide: side)
        return dx * dx + dy * dy <= r * r
    }
}
