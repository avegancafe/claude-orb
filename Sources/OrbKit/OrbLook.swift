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
    /// Spike length, as a fraction of the orb's core radius.
    public static let spikeHeight: Float = 0.75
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
    /// Warble height, as a fraction of the core radius.
    public static let warbleAmplitude: Float = 0.07
    /// How fast the warble churns.
    public static let warbleSpeed: Float = 0.45
    /// Size of the warble's blobs: higher means smaller, busier blobs.
    public static let warbleScale: Float = 1.6

    // MARK: Rendering budget

    /// Icosphere subdivision level. 6 gives about 41k vertices, enough for
    /// spike tips to read as points.
    public static let meshSubdivisions = 6
    /// Frame rate of the always-on animation. Low on purpose: the orb runs all
    /// day on laptops.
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
    public static let hitSpikeFraction: Float = 0.14

    /// The farthest any surface point can get from the centre, in object units
    /// (the core sphere has radius 1). Noise can overshoot its nominal range a
    /// little, hence the 1.5.
    public static var maxRadius: Float {
        1 + OrbLook.spikeHeight * (1 + OrbLook.spikePulse) + OrbLook.warbleAmplitude * 1.5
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
