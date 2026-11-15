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
    public static let spikeWidth: Float = 0.27
    /// The tip's width as a fraction of the body's. Smaller is sharper, but
    /// the tip always stays rounded.
    public static let spikeTipNarrowness: Float = 0.38
    /// How much of a spike's height is the narrow tip rather than the soft body.
    public static let spikeTipShare: Float = 0.5
    /// How far each spike sways around its base direction, in radians.
    public static let spikeSway: Float = 0.07
    /// How fast spikes sway, and their widths breathe.
    public static let spikeMotionSpeed: Float = 0.45

    // Ferrofluid bounce: each spike hangs from an imaginary magnet above it, a
    // damped spring that gets kicked now and then and rings down.

    /// Average bounce frequency, in radians per second (about 0.9 bounces a second).
    public static let spikeBounceFrequency: Float = 5.5
    /// Each spike's frequency is the average times 1 ± this, so they bob out of step.
    public static let spikeBounceFrequencySpread: Float = 0.3
    /// Average damping ratio: lower rings longer and springier, 1 doesn't bounce.
    public static let spikeBounceDamping: Float = 0.16
    /// Each spike's damping is the average times 1 ± this.
    public static let spikeBounceDampingSpread: Float = 0.35
    /// Average time between kicks for one spike, in seconds.
    public static let spikeKickInterval: Double = 3.5
    /// How irregular the kicks are: 0 on a steady beat, 1 anywhere in their slot.
    public static let spikeKickIrregularity: Double = 0.9
    /// How hard the strongest kick throws a spike, as a fraction of its height.
    public static let spikeKickStrength: Float = 0.35
    /// How hard a passing drop ring kicks a spike, as a fraction of its height,
    /// for a ring at full height.
    public static let spikeRingKickStrength: Float = 0.25
    /// The furthest a bounce can stretch or squash a spike, as a fraction of
    /// its height. Kicks that pile up are softly limited to this.
    public static let spikeBounceLimit: Float = 0.3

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
    public static let spikeTipLean: Float = 0.02
    /// How far each tip wobbles around its lean over time, in radians per axis.
    public static let spikeTipWobble: Float = 0.01

    // MARK: Material (one semi-matte orange)

    /// The orb's only colour, a semi-matte orange (non-linear RGB, 0...1).
    public static let color = SIMD3<Float>(0.95, 0.50, 0.16)
    /// 0 is glossy, 1 is fully matte. Drives the specular highlight's spread.
    public static let roughness: Float = 0.65
    /// Strength of the soft specular highlight.
    public static let specularStrength: Float = 0.18
    /// Share of the lighting that comes from the soft ambient fill (in Cel,
    /// before the light is cut into bands).
    public static let ambient: Float = 0.35
    /// Direction the key light comes from (towards the light), upper-left and
    /// in front. Kept off the view axis so the highlight never sits dead centre.
    public static let lightDirection = SIMD3<Float>(-0.5, 0.6, 0.65)

    // MARK: Cel theme (toon bands, a hard highlight, an ink outline, on twos)

    // Every tone is the theme's one colour, darkened (a multiplier on it) or
    // lifted towards white, so the single-colour rule holds. Cel lights its
    // bands from a smoothed surface (no fine warble, no flank rings), so they
    // read as a few big shapes; the fine detail still moves the silhouette.

    /// How many hard bands the light is cut into: shadow, mid, lit. 1...4.
    public static let celBandCount = 3
    /// Light levels (0...1, ambient fill included) where each band after the
    /// first begins. Needs `celBandCount - 1` values, rising.
    public static let celBandThresholds: [Float] = [0.5, 0.8]
    /// Each band's brightness, as a multiplier on `color`, darkest first.
    /// Needs `celBandCount` values.
    public static let celBandTones: [Float] = [0.6, 0.82, 1.0]
    /// Half-width of the step at a band's or the highlight's edge, in pixels'
    /// worth of light change: just enough to keep edges clean, not jagged.
    public static let celEdgeSoftness: Float = 0.75
    /// The hard highlight shows where the half-vector's cosine tops this.
    /// Higher is a smaller spot: about one per spike that faces the light.
    public static let celSpecularCutoff: Float = 0.985
    /// How far the highlight lifts the orange towards white, 0...1.
    public static let celSpecularTone: Float = 0.38
    /// Thickness of the ink outline round the silhouette, as a fraction of
    /// the core radius (an inverted hull pushed out along the normals).
    public static let outlineWidth: Float = 0.024
    /// Interior lines (where a spike's edge passes in front of the body): how
    /// far, as a fraction of the core radius, the edge must stand in front of
    /// the surface behind it. Higher draws fewer lines; shallow folds of the
    /// warble stay unlined.
    public static let interiorLineThreshold: Float = 0.02
    /// Interior lines' thickness, as a fraction of the core radius. A bit
    /// thinner than the outer outline.
    public static let interiorLineWidth: Float = 0.018
    /// Interior lines ease in over this much more depth gap past the
    /// threshold, so a line's short ends taper instead of leaving specks.
    public static let interiorLineFade: Float = 0.03
    /// Thickness of the ink outline round a pin, as a fraction of the core
    /// radius. Thinner than the orb's: the pin's stem is only 0.012 thick.
    public static let pinOutlineWidth: Float = 0.007
    /// The ink's brightness, as a multiplier on `color`: a near-black orange,
    /// for the outline and the interior lines alike.
    public static let outlineTone: Float = 0.22
    /// Cel's warble height. Lower than Ferrofluid's: on twos, fine motion reads as noise.
    public static let celWarbleAmplitude: Float = 0.022
    /// Cel's warble gain: its finer layers are weaker than Ferrofluid's.
    public static let celWarbleGain: Float = 0.35
    /// Cel's flank rings, as a fraction of a spike's width: half Ferrofluid's.
    public static let celFlankRingAmount: Float = 0.04

    // MARK: Motion

    /// Constant spin around the orb's own axis, in radians per second.
    public static let rotationSpeed: Float = 0.25
    /// How far the spin axis leans towards the viewer, in radians.
    public static let axisTilt: Float = 0.35
    /// Warble height, as a fraction of the core radius: the big slow blobs.
    public static let warbleAmplitude: Float = 0.03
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
    public static let warbleGain: Float = 0.5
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

    // Drops: circular ripples spreading out across the liquid from where a
    // drop lands, at fixed pseudo-random times and places. Overlapping rings
    // add up, so they interfere.

    /// How many drop sources take turns. About this many ring trains are on the surface at once.
    public static let dropSourceCount = 3
    /// Average time between drops from one source, in seconds.
    public static let dropInterval: Double = 6
    /// How long a drop's rings last, in seconds.
    public static let dropLifetime: Double = 10
    /// How fast the rings spread, in radians per second across the surface.
    public static let dropSpeed: Float = 0.32
    /// Distance between ring crests, in radians.
    public static let dropWavelength: Float = 0.24
    /// Width of a drop's train of rings when it lands, in radians.
    public static let dropRingWidth: Float = 0.3
    /// How fast the train widens, as a fraction of its starting width per second.
    public static let dropRingSpread: Float = 0.15
    /// Ring height, as a fraction of the core radius, as the drop lands.
    public static let dropAmplitude: Float = 0.07
    /// Time for a drop's rings to fade to about a third of their height, in seconds.
    public static let dropDecay: Double = 5
    /// Seconds a drop takes to rise in as it lands, and to fade out at the end of its life.
    public static let dropEaseIn: Double = 0.6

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

    // Peaks bounce like the spikes: each hangs from its own spring.

    /// How fast a peak bounces, in radians per second. A little quicker than the spikes.
    public static let peakBounceFrequency: Float = 7
    /// Each peak's frequency is the average times 1 ± this, so peaks bounce out of step.
    public static let peakBounceFrequencySpread: Float = 0.15
    /// A peak's damping ratio: lower rings longer.
    public static let peakBounceDamping: Float = 0.12
    /// How hard a new question kicks its peak, as a fraction of the peak's height.
    public static let peakQuestionKick: Float = 0.45
    /// Waiting: average time between the small kicks that make a peak twitch, in seconds.
    public static let peakWaitKickInterval: Double = 0.7
    /// Waiting: how irregular the twitch kicks are, 0 (steady) ... 1 (anywhere in their slot).
    public static let peakWaitKickIrregularity: Double = 1
    /// Waiting: how hard each twitch kick is, as a fraction of the peak's height.
    public static let peakWaitKickStrength: Float = 0.12
    /// The furthest a bounce can stretch or squash a peak, as a fraction of its height.
    public static let peakBounceLimit: Float = 0.35
    /// How far a peak's tip jerks sideways at its biggest bounce, in radians.
    public static let peakTwitchLean: Float = 0.02

    /// Working: height of the rings rippling across a valley, as a fraction of the core radius.
    public static let valleyRippleAmplitude: Float = 0.014
    /// Working: distance between the valley's ripple rings, in radians.
    public static let valleyRippleLength: Float = 0.1
    /// Working: how fast the rings spread outwards, in radians per second.
    public static let valleyRippleSpeed: Float = 0.06

    // MARK: Pins and the hover ripple

    // PROVISIONAL: "How do sessions shape the terrain?"

    /// The pin's colour, Anthropic red (#C8402A, non-linear RGB, 0...1). The
    /// only colour on the orb that isn't orange.
    public static let pinColor = SIMD3<Float>(200, 64, 42) / 255
    /// Length of a pin's stem above its peak, as a fraction of the core radius.
    public static let pinStemLength: Float = 0.34
    /// Radius of a pin's stem, as a fraction of the core radius.
    public static let pinStemRadius: Float = 0.012
    /// Radius of a pin's ball head, as a fraction of the core radius.
    public static let pinHeadRadius: Float = 0.055
    /// Smallest clickable radius round a pin's head, in points, so a small orb's
    /// pins stay easy to hit.
    public static let pinHitRadius: Double = 9

    /// Hover ripple: height of the ring spreading from under the pointer, as a
    /// fraction of the core radius. One crisp crest, unlike a working valley's
    /// fine, many-ringed ripple.
    public static let hoverRingAmplitude: Float = 0.05
    /// Hover ripple: half-width of the ring's crest, in radians.
    public static let hoverRingWidth: Float = 0.09
    /// Hover ripple: how fast a ring spreads, in radians per second. Much
    /// faster than any other ripple on the orb.
    public static let hoverRingSpeed: Float = 1.1
    /// Hover ripple: how long one ring lasts, in seconds.
    public static let hoverRingLifetime: Double = 1.5
    /// Hover ripple: seconds between rings while the pointer rests on the ball.
    public static let hoverRingInterval: Double = 0.8
    /// Most hover rings alive at once.
    public static let maxHoverRings = 3

    // MARK: Rendering budget

    /// Icosphere subdivision level. 6 gives about 41k vertices, enough for
    /// spike tips to read as points.
    public static let meshSubdivisions = 6
    /// Cel: poses per second. Every animated value (spin, warble, drops,
    /// bounces, marks, pins, the hover ripple) holds each pose for 1/12 s:
    /// "on twos" at 24 fps, for a crisp, hand-animated snap.
    public static let animationStepRate: Double = 12
    /// Cel: frame rate the view ticks at, two frames per pose. Frames that
    /// would repeat a pose skip the GPU, so it costs 12 renders a second. The
    /// tick also drives click-through and hover, so it stays above the pose rate.
    public static let celFramesPerSecond = 24
    /// Frame rate of the always-on, continuous animation (Ferrofluid). Low on
    /// purpose: the orb runs all day on laptops.
    public static let framesPerSecond = 30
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
        let tallestSpike = OrbLook.spikeHeight * (1 + OrbLook.spikeHeightVariation) * (1 + OrbLook.spikeBounceLimit)
        // Crests from different drops rarely line up, so two crests' worth.
        let drops = OrbLook.dropAmplitude * Float(min(OrbLook.dropSourceCount, 2))
        // Marks clear the spikes around them and peaks stay below the tallest
        // spike, so only a working valley's ripple can add height.
        let peak = OrbLook.peakMaxHeight * (1 + OrbLook.peakBounceLimit)
        let terrain = max(tallestSpike, peak) + OrbLook.valleyRippleAmplitude + OrbLook.hoverRingAmplitude
        // The largest of any theme, so the orb keeps its size (and the
        // hit-test its disc) when the theme changes. A theme's ink outline is
        // drawn just outside its surface.
        let themes = OrbTheme.all.map { theme in
            var layers: Float = 0, layer: Float = 1
            for _ in 0..<OrbLook.warbleOctaves {
                layers += layer
                layer *= theme.motion.warbleGain
            }
            return theme.motion.warbleAmplitude * layers * 1.5 + theme.outlineWidth
        }
        return 1 + terrain + (themes.max() ?? 0) + drops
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
