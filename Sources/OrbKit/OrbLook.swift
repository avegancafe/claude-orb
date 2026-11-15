import CoreGraphics
import simd

/// How the orb looks and moves.
///
/// PLACEHOLDERS: every value here is a first guess so the walking skeleton has
/// something to draw. The open ticket "How does the orb look and move?" will
/// tune them. Keep them together in this one place so that tuning is a
/// one-file change.
public enum OrbLook {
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

    // MARK: J2 Navy theme (one navy, semi-gloss, a cool rim)

    /// J2 Brand Navy, #292D4E (ADR-0001), the theme's only colour.
    public static let navyColor = SIMD3<Float>(41, 45, 78) / 255
    /// Glossier than Ferrofluid's semi-matte: a tighter, brighter highlight
    /// gives the dark body its shape.
    public static let navyRoughness: Float = 0.42
    /// Strength of the semi-gloss highlight.
    public static let navySpecularStrength: Float = 0.3
    /// More ambient fill than Ferrofluid, so the shadow side of a body this
    /// dark stays navy instead of going black.
    public static let navyAmbient: Float = 0.5
    /// Tint of the rim light round the silhouette: a cool, pale blue. Light,
    /// not a second body colour: it only shows at grazing angles.
    public static let navyRimColor = SIMD3<Float>(0.62, 0.72, 1.0)
    /// How bright the rim light gets at the very edge, so the silhouette
    /// holds on a dark wallpaper.
    public static let navyRimStrength: Float = 0.5
    /// Fresnel falloff: higher keeps the rim to a thinner band at the edge.
    public static let navyRimPower: Float = 2.5

    // MARK: Jelly theme (a candy/claymation gummy)

    // A sour green-apple gummy: saturated, nothing like the other themes, and
    // the red pin's complement, so a waiting pin pops off it. Every tone is
    // the one green darkened or lifted towards white, so its hue never moves.

    /// The gummy's only colour, sour green apple (#78D62E).
    public static let jellyColor = SIMD3<Float>(120, 214, 46) / 255
    /// Light levels where each band after the first begins, rising. The
    /// light already holds the translucency: thin edges glow, the core is deep.
    public static let jellyBandThresholds: [Float] = [0.42, 0.66, 0.9]
    /// Each band as a multiplier on the colour, darkest (the thick core) first.
    public static let jellyBandTones: [Float] = [0.5, 0.7, 0.86, 1.0]
    /// How far the brightest band (light glowing through a thin edge) is
    /// lifted towards white.
    public static let jellyGlowLift: Float = 0.4
    /// Half-width of band edges, in pixels' worth of change: posterized, but
    /// soft like a gummy, not hard like Cel.
    public static let jellyBandSoftness: Float = 1.6
    /// Wrap lighting: how far light bleeds round past the terminator, as
    /// light does through jelly.
    public static let jellyWrap: Float = 0.6
    /// Glow at thin, grazing edges, where light passes through.
    public static let jellyGlowStrength: Float = 0.35
    /// The glow's falloff from the edge: higher keeps it nearer the edge.
    public static let jellyGlowPower: Float = 1.8
    /// The bright inner core: light scattered inside the gummy glows most
    /// where it is deepest, facing the viewer.
    public static let jellyCoreGlow: Float = 0.32
    /// The core's falloff: higher keeps the bright core smaller.
    public static let jellyCorePower: Float = 7
    /// Share of the light from the ambient fill.
    public static let jellyAmbient: Float = 0.4
    /// The sticker highlight: a flat, near-white bean where the surface faces
    /// the light. Its size (half-length, in normal-space units)...
    public static let jellyStickerSize: Float = 0.3
    /// ...how much longer than wide it is...
    public static let jellyStickerElongation: Float = 2.6
    /// ...and how far towards white it is lifted.
    public static let jellyStickerLift: Float = 0.9
    /// The ink outline's resting thickness, as a fraction of the core radius.
    /// At its fullest breath it matches Cel's outline, so it doesn't widen
    /// `OrbGeometry.maxRadius` and shrink every theme.
    public static let jellyOutlineWidth: Float = 0.0184
    /// Ink outline thickness round a pin.
    public static let jellyPinOutlineWidth: Float = 0.007
    /// The ink's brightness, as a multiplier on the colour: a deep green.
    public static let jellyOutlineTone: Float = 0.3
    /// How far the outline's thickness breathes either way, as a fraction of
    /// its resting width.
    public static let jellyOutlineBreath: Float = 0.3
    /// Breaths per second, a slow swell running round the silhouette.
    public static let jellyBreathRate: Float = 0.35
    /// The outline "boils" like a hand-drawn line on held steps, this many a
    /// second, while the body itself moves smoothly.
    public static let jellyBoilRate: Float = 6
    /// The boil's share of the breath, 0...1 (the rest is the smooth swell).
    public static let jellyBoilShare: Float = 0.45
    /// The breath swells with the jiggle: at rest the outline breathes this
    /// share of `jellyOutlineBreath`, and all of it once a tower moves at
    /// `jellyJiggleFullSpeed` (core radii per second) or faster.
    public static let jellyRestBreath: Float = 0.35
    public static let jellyJiggleFullSpeed: Float = 0.6
    /// Sugar sparkle: a few tiny glints across the body, re-drawn on the
    /// boil's steps. Share of cells with a glint...
    public static let jellySparkleDensity: Float = 0.05
    /// ...cell size (view heights, where the orb faces the viewer; the cells
    /// are on the orb and turn with it)...
    public static let jellySparkleCell: Float = 0.02
    /// ...and how far a glint is lifted towards white.
    public static let jellySparkleLift: Float = 0.7
    /// Physics: a slower, springier magnet than Ferrofluid's (ω, radians per
    /// second; ζ), so a tower rising or snapping back jiggles for a while.
    public static let jellyMagnetFrequency: Float = 4.5
    public static let jellyMagnetDamping: Float = 0.07
    /// Waves: slower and much less damped (γ), and a softer pull back to
    /// round (k), so the body sloshes and wobbles as one.
    public static let jellyWaveSpeed: Float = 0.38
    public static let jellyWaveDamping: Float = 0.3
    public static let jellyWaveStiffness: Float = 1.2
    /// A rock dropped in the jelly squashes the whole gummy by this share of
    /// its radius (per unit of the press's share), and it wobbles back.
    public static let jellyClickWobble: Float = 0.04

    // MARK: Sea urchin theme (a risograph print, underwater)

    // One violet ink printed in halftone dots on paper that is the same violet
    // lifted towards white, so the body is still one colour. The light under
    // the dots is underwater light: caustics drifting down from the surface,
    // a haze that lifts the far edges, a dimmer underside.

    /// The ink, deep violet (#54218C).
    public static let urchinColor = SIMD3<Float>(84, 33, 140) / 255
    /// The paper: the ink lifted this far towards white. Opaque.
    public static let urchinPaperLift: Float = 0.8
    /// Paper grain: the lift wanders by up to this much either way, a fibrous
    /// tooth under the ink.
    public static let urchinPaperGrain: Float = 0.05
    /// Halftone cell size, as a fraction of the view's height, where the orb
    /// faces the viewer. The screen is printed on the orb (a grid of cells on
    /// the sphere), so it turns with it and has no angle of its own.
    public static let urchinDotCell: Float = 0.018
    /// ...but never smaller than this many pixels, so the dots stay crisp
    /// on a small, non-retina orb.
    public static let urchinMinDotPixels: Float = 6
    /// Ink grain: how much the dots' edges are roughened, 0...1.
    public static let urchinGrain: Float = 0.12
    /// How much the caustics brighten the body.
    public static let urchinCausticStrength: Float = 0.8
    /// Caustic cells across the view.
    public static let urchinCausticScale: Float = 3
    /// How fast the caustics drift and churn.
    public static let urchinCausticSpeed: Float = 0.35
    /// How thin the caustic lines are: higher, thinner.
    public static let urchinCausticSharpness: Float = 2.5
    /// Wrap lighting, soft as underwater light.
    public static let urchinWrap: Float = 0.5
    /// Depth haze: how far grazing edges are lifted towards the paper.
    public static let urchinFog: Float = 0.2
    /// How much darker the underside is, far from the light above.
    public static let urchinDepthDarkening: Float = 0.35
    /// A low-contrast highlight.
    public static let urchinSpecularStrength: Float = 0.12
    /// Share of the light from the ambient fill.
    public static let urchinAmbient: Float = 0.15
    /// The underwater light's overall level before the caustics: below 1,
    /// so even the lit side takes some ink and the caustics can carve bright
    /// paper veins through it.
    public static let urchinLightLevel: Float = 0.62
    /// Towers are spines: this much narrower than other themes' towers.
    public static let urchinSpineWidthScale: Float = 0.6
    /// Ink gamma: below 1 lays down more ink in the mid-tones, as a riso
    /// drum does, so the form reads in solid shadow.
    public static let urchinInkGamma: Float = 0.6
    /// The key line: solid ink round the silhouette, where the surface faces
    /// away by more than this (0 is edge-on, 1 faces the viewer).
    public static let urchinKeyLine: Float = 0.16
    /// Misregistration: the ink sits this far off the shape (fraction of the
    /// view), leaving a sliver of bare paper down one side of the silhouette.
    public static let urchinMisregistration = SIMD2<Float>(0.006, -0.004)
    /// Bubbles from working towers' feet: one about this often (seconds)...
    public static let urchinBubbleInterval: Double = 0.8
    /// ...this irregularly (share of the interval)...
    public static let urchinBubbleIrregularity: Double = 0.7
    /// ...tracked this long (seconds); most pop at the silhouette first.
    public static let urchinBubbleLifetime: Double = 5
    /// Terminal rise speed (view heights per second) and drag time (seconds).
    public static let urchinBubbleSpeed: Float = 0.11
    public static let urchinBubbleDragTime: Float = 0.5
    /// Wobble: side to side (view heights) and how often (Hz).
    public static let urchinBubbleWobble: Float = 0.008
    public static let urchinBubbleWobbleRate: Float = 1.6
    /// Radius when released (view heights), and how much it grows as it rises.
    public static let urchinBubbleRadius: Float = 0.016
    public static let urchinBubbleGrowth: Float = 0.4
    /// A foot turned further from the viewer than this (view-space z of its
    /// anchor) releases no visible bubbles.
    public static let urchinBubbleMinFacing: Float = 0.1
    /// The bubble's ink ring, as a share of its radius.
    public static let urchinBubbleRing: Float = 0.28

    /// Physics: a lazy spin, as if drifting.
    public static let urchinRotationSpeed: Float = 0.16
    /// Spines are slow, heavily damped springs (fluid drag): ω, ζ.
    public static let urchinMagnetFrequency: Float = 2.2
    public static let urchinMagnetDamping: Float = 0.75
    /// Ripples are slow and muffled: low speed, high damping.
    public static let urchinWaveSpeed: Float = 0.22
    public static let urchinWaveDamping: Float = 1.8
    public static let urchinWaveStiffness: Float = 2.5
    /// Clicks underwater: the heavy fluid smears each pulse over a couple of
    /// seconds, so a burst's pulses come this far apart: three slow thumps.
    public static let urchinClickPulseGap: Double = 24 / animationStepRate
    /// The current: each spine's tip sways this far (radians), this many
    /// times a second, phase-shifted from spine to spine.
    public static let urchinCurrentSway: Float = 0.05
    public static let urchinCurrentRate: Float = 0.18

    // MARK: Cel theme (toon bands, a hard highlight, an ink outline, on twos)

    // Every tone is the theme's one colour, darkened (a multiplier on it) or
    // lifted towards white, so the single-colour rule holds.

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
    /// Higher is a smaller spot.
    public static let celSpecularCutoff: Float = 0.985
    /// How far the highlight lifts the orange towards white, 0...1.
    public static let celSpecularTone: Float = 0.38
    /// Thickness of the ink outline round the silhouette, as a fraction of
    /// the core radius (an inverted hull pushed out along the normals).
    public static let outlineWidth: Float = 0.024
    /// Interior lines (where a tower's edge passes in front of the body): how
    /// far, as a fraction of the core radius, the edge must stand in front of
    /// the surface behind it. Higher draws fewer lines; shallow folds of the
    /// waves stay unlined.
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

    // MARK: Motion

    /// Constant spin around the orb's own axis, in radians per second.
    public static let rotationSpeed: Float = 0.25
    /// How far the spin axis leans towards the viewer, in radians.
    public static let axisTilt: Float = 0.35

    // MARK: Towers and magnets

    // PROVISIONAL: "How do sessions shape the terrain?"
    // Every value in this section is a placeholder until that decision is settled.
    //
    // Each ongoing session has a magnet above its anchor. Its pull is how tall
    // its tower stands at rest; the tower itself is a damped spring chasing
    // that pull, so every change in the pull makes it bob and, as it moves,
    // push the fluid at its foot into waves.

    /// Most sessions whose marks are drawn at once: the most recently active ones.
    public static let maxMarks = 64
    /// A new magnet's pull: the tower a session raises before any work, as a
    /// fraction of the core radius.
    public static let towerMinHeight: Float = 0.24
    /// The strongest pull, however much work the session does.
    public static let towerMaxHeight: Float = 0.62
    /// Work minutes it takes the pull to cover about 63% of the way from the
    /// least to the most. Each further minute adds less.
    public static let towerGrowthMinutes: Float = 20
    /// Angular radius of a tower's soft body on the core sphere, in radians.
    public static let towerWidth: Float = 0.24
    /// The tip's width as a fraction of the body's. Smaller is sharper.
    public static let towerTipNarrowness: Float = 0.38
    /// How much of a tower's height is the narrow tip rather than the soft body.
    public static let towerTipShare: Float = 0.5
    /// How far past its pull a bouncing tower may stretch, as a fraction of
    /// the strongest pull; softly limited, so pile-ups stay in view.
    public static let towerOvershootLimit: Float = 0.45
    /// How far below the surface a snapped-back tower may dip, as a fraction
    /// of the core radius, before springing back up.
    public static let towerDipLimit: Float = 0.12
    /// How far a tower's tip leans with its bounce, in radians per unit of
    /// upward speed (core radii per second).
    public static let towerTipLean: Float = 0.02
    /// Each magnet's frequency is the theme's times 1 ± this, so towers bob out of step.
    public static let magnetFrequencySpread: Float = 0.15
    /// A question's yank: the upward speed it gives the tower, in its pulls
    /// per second, scaled by the magnet's frequency.
    public static let questionYank: Float = 0.55
    /// Each work event pulls this much harder (core radii), easing off again.
    public static let workPullBump: Float = 0.035
    /// How long a work event's extra pull takes to ease to about a third, in seconds.
    public static let workPullEase: Double = 2.5
    /// Flutter: a magnet's pull changes at random about this often, in seconds
    /// (each change lands anywhere in its slot, so 1-4 s apart).
    public static let flutterInterval: Double = 2.5
    /// Flutter: each change sets the pull to its base times 1 ± up to this.
    public static let flutterAmount: Float = 0.15
    /// Waiting: the flutter is quicker, so the tower keeps bobbing.
    public static let waitingFlutterInterval: Double = 0.7
    /// Waiting: the size of the quicker flutter, as a fraction of the pull.
    public static let waitingFlutterAmount: Float = 0.12
    /// Done with its turn (the session still open): the tower stands quietly,
    /// its magnet fluttering only this much.
    public static let idleFlutterAmount: Float = 0.04

    // MARK: Valleys (what a snap-back leaves behind) and erosion

    // PROVISIONAL: "How do sessions shape the terrain?"
    //
    // A magnet stretches the surface past where it fully recovers: when it
    // lets go, the surface keeps a plastic set that grows with how hard and
    // how long it pulled, up to a limit. The fluid is kept, not lost: the
    // valley is a low mound inside a shallow moat with the same volume.

    /// The tallest a valley's mound gets, as a fraction of the core radius.
    public static let valleyMaxHeight: Float = 0.08
    /// Pull × work minutes it takes the set to reach about 63% of its limit.
    public static let valleySaturation: Float = 4
    /// The mound's angular radius, in radians; the moat lies just outside.
    public static let valleyWidth: Float = 0.2
    /// Time for erosion to halve a valley, in seconds.
    public static let erosionHalfLife: Double = 3 * 24 * 3600
    /// Valleys eroded below this fraction of their full size aren't drawn.
    public static let markFadeThreshold: Float = 0.01

    // MARK: Waves (the warble)

    // The fluid's surface is a damped wave equation on the sphere, stepped at
    // a fixed rate: h_tt = c²∇²h − γ·h_t − k·h + forcing. Nothing forces it
    // on its own, so with nothing happening it settles still. The theme sets
    // c, γ and k (see `OrbTheme.Motion`).

    /// The wave grid: an icosphere this many subdivisions deep (10k points).
    /// Its points are the first ones of the render mesh.
    public static let waveGridSubdivisions = 5
    /// Wave steps per second. Fixed, so the waves move the same at any frame rate.
    public static let waveStepRate: Double = 60
    /// How hard a moving tower pushes the fluid at its foot: the push per
    /// unit of tower speed, spread over a ring round the foot.
    public static let footCoupling: Float = 5
    /// Where round a tower its foot pushes, as a multiple of the tower's width.
    public static let footRingRadius: Float = 0.9
    /// How wide the ring is, in radians.
    public static let footRingWidth: Float = 0.08
    /// The highest a wave is drawn, as a fraction of the core radius; taller
    /// ones are softly flattened.
    public static let waveMaxHeight: Float = 0.06
    /// After a gap longer than this (seconds: a sleep, the orb hidden), the
    /// fluid starts again at rest instead of catching up.
    public static let waveMaxCatchUp: Double = 2

    // MARK: Raindrops and the click ripple

    // Both are impulses into the wave simulation: a quick downward push
    // round a point that dents the surface and sends rings out. They move
    // only the bare surface: round a mark (out to `markClearance`) they
    // don't push at all. The theme sets how often and how hard
    // (`OrbTheme.Motion`).
    // PROVISIONAL: "How does the orb look and move?"

    /// Raindrops: on average this many seconds apart (each theme can change it).
    public static let raindropInterval: Double = 5.5
    /// Raindrops: how far each can land from the even beat, in seconds. With
    /// the default interval, drops come 3 to 8 seconds apart.
    public static let raindropJitter: Double = 2.5
    /// Raindrops: how hard each pushes the surface down, in core radii per
    /// second at its centre. Small: a ping, not a splash.
    public static let raindropStrength: Float = 0.9
    /// Raindrops: the push's angular radius, in radians.
    public static let raindropRadius: Float = 0.05
    /// Clicks are a rock dropped in a lake: a crater punched in, a jet
    /// springing back up out of it, then a train of rings spreading far.
    ///
    /// How hard a firm press's crater punches in, in core radii per second.
    public static let clickStrength: Float = 2.4
    /// The crater's angular radius for a firm press, in radians: twice a
    /// fingertip's, far wider than a drop. Pressure sets the rock's size:
    /// the radius goes with the square root of the press's share, from
    /// `clickRockSizes.lowerBound` (a pebble) to `upperBound` (a force
    /// click's big rock) times this.
    public static let clickRadius: Float = 0.16
    public static let clickRockSizes: ClosedRange<Float> = 0.55...1.4
    /// The jet: as the crater fills, its middle springs back up past the
    /// rest level into a short column, then falls back. It's an upward push
    /// this long after the impact (whole animation steps, so it lands on a
    /// Cel pose), this narrow (a share of the crater's radius) and this
    /// strong (a share of the crater's push).
    public static let clickJetDelay: Double = 4 / animationStepRate
    public static let clickJetRadius: Float = 0.6
    public static let clickJetShare: Float = 3
    /// The ring train: the impact and two more pulses at the spot, each
    /// sending out its own ring, with these strengths (shares of the
    /// crater's), `clickPulseGap` apart.
    public static let clickPulses: [Float] = [1, 0.7, 0.5]
    /// Seconds between the ring train's pulses. The fluid's waves are slow
    /// and soft (a pulse passes a point over about a second), so pulses much
    /// closer than this merge into one dent; a second apart, each leaves its
    /// own ring. Whole animation steps, so on Cel each lands on a pose.
    public static let clickPulseGap: Double = 12 / animationStepRate
    /// A body's wobble after an impact (themes with `clickBodyWobble`): its
    /// frequency (Hz) and how fast it dies away (seconds, 1/e), and the most
    /// squash however many pile up (a share of the radius).
    public static let bodyWobbleRate: Double = 2.6
    public static let bodyWobbleDecay: Double = 0.6
    public static let bodyWobbleMax: Float = 0.1
    /// The fastest any push (a drop or a pile of clicks) leaves the surface
    /// moving, in core radii per second: rapid force clicks on one spot stack
    /// up to this and no further.
    public static let pushMaxSpeed: Float = 8
    /// Clicks: a mouse (which reports no pressure) clicks at this share of full strength.
    public static let clickMouseShare: Float = 0.6
    /// Clicks: the lightest Force Touch press, as a share of full strength;
    /// the firmest is 1.
    public static let clickLightShare: Float = 0.3
    /// Clicks: a force click (the second, deeper stage) multiplies the strength by this.
    public static let forceClickBoost: Float = 2
    /// How far round a mark's anchor raindrops and clicks don't push, in
    /// radians: they move only the bare surface, never a tower or valley.
    public static let markClearance: Float = 0.36

    // MARK: Anticipation (the whole orb trembling while a session waits)

    /// The jitter at full strength, as a share of the orb's radius.
    public static let anticipationAmplitude: Float = 0.012
    /// How fast it jitters, in Hz (smooth noise at this rate, not a sine).
    public static let anticipationRate: Float = 11
    /// The micro-turn at full strength, in radians (about 0.6°).
    public static let anticipationRotation: Float = 0.011
    /// A faint squash at full strength, a share of the radius.
    public static let anticipationSquash: Float = 0.006
    /// Strength grows by this for each waiting session past the first...
    public static let anticipationPerSession: Float = 0.15
    /// ...and by up to this as the longest wait reaches `anticipationFullWait`
    /// seconds...
    public static let anticipationForWait: Float = 0.3
    public static let anticipationFullWait: Double = 300
    /// ...but never past this (1 is one session that has just started waiting).
    public static let anticipationMaxLevel: Float = 1.6
    /// Easing time constants (seconds): in over about a second (to 95% in
    /// three of these), out a little slower.
    public static let anticipationEaseIn: Double = 0.33
    public static let anticipationEaseOut: Double = 0.5

    // MARK: Turning the orb by hand (OrbSpin)

    /// A fling's speed comes from the drag's last this-many seconds; a
    /// pointer that sat still that long before letting go doesn't fling.
    public static let flingWindow: Double = 0.08
    /// The fastest a fling turns, radians per second.
    public static let flingMaxSpeed: Float = 12
    /// Friction: a fling slows by 1/e every this-many seconds...
    public static let flingFriction: Double = 0.7
    /// ...and stops below this speed (radians per second).
    public static let flingStopSpeed: Float = 0.02
    /// After letting go, the automatic spin eases back to full speed over this long.
    public static let spinEaseBack: Double = 2
    /// The turn's angular acceleration fed to the fluid is capped here
    /// (radians per second squared) and smoothed over this time constant
    /// (seconds): mouse-made speeds are spiky.
    public static let spinMaxAcceleration: Float = 60
    public static let spinAccelerationSmoothing: Double = 0.05
    /// How hard a turn's acceleration sloshes the fluid: the surface tilts
    /// against it, piling up on the trailing side (core radii per second
    /// squared per radian per second squared).
    public static let spinSlosh: Float = 0.08
    /// How far a turn's acceleration leaves the towers' tips lagging (radians
    /// of lag per radian per second squared, before their spring pulls them
    /// back), the lag spring's frequency (radians per second) and damping
    /// ratio, and the most a tip lags (radians).
    public static let towerLagGain: Float = 0.05
    public static let towerLagFrequency: Float = 6
    public static let towerLagDamping: Float = 0.35
    public static let towerLagMax: Float = 0.08

    // MARK: Pins

    // PROVISIONAL: "How do sessions shape the terrain?"

    /// The pin's colour, Anthropic red (#C8402A, non-linear RGB, 0...1). The
    /// only colour on the orb that isn't orange.
    public static let pinColor = SIMD3<Float>(200, 64, 42) / 255
    /// Length of a pin's stem above its tower's tip, as a fraction of the core radius.
    public static let pinStemLength: Float = 0.34
    /// Radius of a pin's stem, as a fraction of the core radius.
    public static let pinStemRadius: Float = 0.012
    /// Radius of a pin's ball head, as a fraction of the core radius.
    public static let pinHeadRadius: Float = 0.055
    /// Smallest clickable radius round a pin's head, in points, so a small orb's
    /// pins stay easy to hit.
    public static let pinHitRadius: Double = 9

    // MARK: Rendering budget

    /// Icosphere subdivision level. 6 gives about 41k vertices, enough for
    /// tower tips to read as points.
    public static let meshSubdivisions = 6
    /// Cel: poses per second. Every animated value (spin, waves, towers,
    /// pins, raindrops, click ripples) holds each pose for 1/12 s:
    /// "on twos" at 24 fps, for a crisp, hand-animated snap.
    public static let animationStepRate: Double = 12
    /// Cel: frame rate the view ticks at, two frames per pose. Frames that
    /// would repeat a pose skip the GPU, so it costs 12 renders a second. The
    /// tick also drives click-through, so it stays above the pose rate.
    public static let celFramesPerSecond = 24
    /// Frame rate of the always-on, continuous animation (Ferrofluid). Low on
    /// purpose: the orb runs all day on laptops.
    public static let framesPerSecond = 30
}

/// Where the orb sits inside its square view. Shared by the projection and the
/// click hit-test so the two always agree, at every size preset.
public enum OrbGeometry {
    /// Fraction of the view's half-width that the farthest tower tip reaches.
    public static let viewFill: Float = 0.94
    /// How far out from the core the clickable disc reaches, in core radii.
    /// Towers are thin, so they pass clicks through.
    public static let hitMargin: Float = 0.04

    /// The farthest anything drawn can get from the centre, in object units
    /// (the core sphere has radius 1): the tallest tower at its softly
    /// limited overshoot on a valley's mound, topped by a wave or by a pin; plus the widest ink outline of any theme, so the
    /// orb keeps its size (and the hit-test its disc) when the theme changes.
    public static var maxRadius: Float {
        let tower = OrbLook.towerMaxHeight * (1 + OrbLook.towerOvershootLimit) + OrbLook.valleyMaxHeight
        let surface = OrbLook.waveMaxHeight
        let pin = OrbLook.pinStemLength + OrbLook.pinHeadRadius
        let outline = OrbTheme.all.map(\.outlineWidth).max() ?? 0
        return 1 + tower + max(surface, pin) + outline
    }

    /// Normalized-device units per object unit.
    public static var projectionScale: Float { viewFill / maxRadius }

    /// Radius of the clickable disc, in the same units as `viewSide`.
    public static func hitRadius(viewSide: CGFloat) -> CGFloat {
        viewSide / 2 * CGFloat(projectionScale * (1 + hitMargin))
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
