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

    // MARK: Ferrofluid theme (glossy black, like the real thing)

    /// Ferrofluid's only colour: near-black and neutral. Real ferrofluid is a
    /// black, oily mirror; almost all of what you see on it is reflection.
    public static let ferrofluidColor = SIMD3<Float>(0.025, 0.025, 0.028)
    /// The faint body showing through under the reflections.
    public static let ferrofluidAmbient: Float = 0.6
    /// Schlick's F0: how much it reflects facing the viewer. Oil-like.
    public static let ferrofluidFresnelBase: Float = 0.06
    /// The reflected studio's brightness below and above the horizon.
    public static let ferrofluidGroundLevel: Float = 0.16
    public static let ferrofluidSkyLevel: Float = 0.85
    /// Where the reflected studio turns from ground to sky (reflected y).
    public static let ferrofluidHorizon: ClosedRange<Float> = -0.05...0.35
    /// The key softbox, reflected: a hard-edged bright patch towards the
    /// light. Its edge as the cosine where it starts and where it's full,
    /// and its brightness (before fresnel).
    public static let ferrofluidSoftboxEdge: ClosedRange<Float> = 0.86...0.93
    public static let ferrofluidSoftboxLevel: Float = 9
    /// A second, dimmer strip light behind and to the right, so the far rim
    /// catches a reflection too.
    public static let ferrofluidFillEdge: ClosedRange<Float> = 0.55...0.8
    public static let ferrofluidFillLevel: Float = 2.2
    /// The light's own tight, white glint on top.
    public static let ferrofluidGlintStrength: Float = 0.9
    public static let ferrofluidGlintShininess: Float = 220
    /// A thin white outline round the silhouette (body and towers), so the
    /// black shape reads cleanly against a dark desktop as it turns. Its
    /// width in points, whatever the orb's size, and its brightness.
    public static let ferrofluidOutlinePoints: Float = 1
    public static let ferrofluidOutlineLevel: Float = 1
    /// The widest the outline may get, in core radii (it's set in points,
    /// so it's widest on the smallest orb); room is kept for it in the view.
    public static let ferrofluidOutlineMaxWidth: Float = 0.04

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

    // MARK: Jelly theme (see-through red jello with chunks suspended in it)

    // A bowl's worth of red jello, see-through: the desktop shows through it,
    // tinted red. Light passing through is absorbed along its path
    // (Beer-Lambert), so thin edges are nearly clear and bright while the
    // thick middle, and a tower seen end on, are a deep red. A few chunks of
    // firmer gelatin hang inside, lagging the body like masses on springs.
    // Every tone is the one red absorbed more or less and lit, so its hue
    // holds; the room's reflection and the highlight are light, not colour.

    /// The jello's only colour, a classic cherry-gelatin crimson (#C8102E):
    /// the light one reference path through it lets through. It leans to the
    /// blue side of red (hue 350°).
    public static let jellyColor = SIMD3<Float>(200, 16, 46) / 255
    /// Optical density: reference paths of absorption per core radius
    /// travelled. Straight through the middle (two radii) lets through
    /// `jellyColor` raised to twice this.
    public static let jellyAbsorption: Float = 0.85
    /// How see-through the jello is drawn, 0...1. The window can only dim
    /// what's behind it, by one alpha for all three channels, never filter
    /// it; so alpha is how much the jello dims green and blue (0, the
    /// physical answer, which hides the desktop behind the red middle)
    /// blended towards how much it dims light overall (1, which lets the
    /// desktop show through but redder).
    public static let jellySeeThrough: Float = 0.7
    /// The red the jello lets through, past what the alpha already lets
    /// through, is added as light, as if over a backdrop this bright (0...1).
    public static let jellyBackdropLevel: Float = 0.55
    /// Light scattered inside: the jello glows its own colour, more where
    /// it absorbs more, lit by the key light wrapped far round...
    public static let jellyScatter: Float = 0.55
    /// ...this far past the terminator, as light does through jelly.
    public static let jellyWrap: Float = 0.6
    /// Share of the scattered light from the ambient fill.
    public static let jellyAmbient: Float = 0.45
    /// Gelatin is mostly water: its refractive index bends each ray towards
    /// the middle, so the path through (and the chunks seen) shift and swell
    /// like through a lens.
    public static let jellyRefractiveIndex: Float = 1.34
    /// A bent ray never cuts a short chord through a ball, so absorbing along
    /// it alone would leave no thin, clear edge. The path the light is
    /// absorbed along goes this share of the way from the straight ray's to
    /// the bent one's: the middle darkens a touch, the edges stay clear.
    public static let jellyRefractedPathShare: Float = 0.3
    /// Fresnel reflection facing the viewer (Schlick's F0, a little over
    /// water's 0.02 so the room shows); it rises to all of it at the edge,
    /// where the jello turns into a clear, bright rim.
    public static let jellyFresnelBase: Float = 0.04
    /// The room the surface reflects: this bright below the horizon...
    public static let jellyGroundLevel: Float = 0.2
    /// ...and this bright above it.
    public static let jellySkyLevel: Float = 0.95
    /// The wet highlight: strength...
    public static let jellySpecularStrength: Float = 1.1
    /// ...and tightness (a Blinn-Phong exponent): small and sharp, wet.
    public static let jellyShininess: Float = 140
    /// A broad, faint sheen round the highlight: strength...
    public static let jellySheen: Float = 0.08
    /// ...and spread (a Blinn-Phong exponent).
    public static let jellySheenPower: Float = 8
    /// The reflected room turns from ground to sky across this band of the
    /// reflected ray's height (-1 straight down, 1 straight up).
    public static let jellyHorizon: ClosedRange<Float> = -0.3...0.5
    /// Path through a tower standing past the core, seen against the
    /// desktop (core radii), at full height...
    public static let jellyTowerPath: Float = 0.45
    /// ...reached this far (core radii) out from the core's surface.
    public static let jellyTowerPathRamp: Float = 0.15
    /// The caustic: light focused through the ball onto its far side, a
    /// soft glow inside the rim opposite the light. Strength...
    public static let jellyCausticStrength: Float = 0.5
    /// ...how tightly it hugs the side opposite the light...
    public static let jellyCausticPower: Float = 3
    /// ...how far it is lifted towards white (light, not a second colour)...
    public static let jellyCausticLift: Float = 0.35
    /// ...where it sits: it rises across this band of how far the surface
    /// has turned from the viewer (0 facing, 1 at the silhouette)...
    public static let jellyCausticBand: ClosedRange<Float> = 0.15...0.55
    /// ...and fades out across this one, short of the clear rim...
    public static let jellyCausticFade: ClosedRange<Float> = 0.75...0.97
    /// ...with its shimmer's noise this many cells across the body...
    public static let jellyCausticShimmerScale: Float = 3
    /// ...and a slow shimmer through it (share of it, and cycles per second),
    /// on the wall clock.
    public static let jellyCausticShimmer: Float = 0.35
    public static let jellyCausticRate: Float = 0.25

    // Chunks: firmer gelatin cut into rough cubes, suspended inside.

    /// How many chunks hang in the jello (at most `jellyMaxChunks`).
    public static let jellyChunkCount = 6
    /// The most the shader takes.
    public static let jellyMaxChunks = 8
    /// A chunk's half-width (core radii), each picked in this range...
    public static let jellyChunkSizes: ClosedRange<Float> = 0.085...0.125
    /// ...then each axis stretched or squeezed by up to this share, so no two
    /// are the same box.
    public static let jellyChunkIrregularity: Float = 0.3
    /// Each chunk's tone, a multiplier on the colour, picked in this range.
    public static let jellyChunkTones: ClosedRange<Float> = 0.72...1.0
    /// Chunks are denser gelatin: they absorb this many times as much per
    /// unit of path as the jello round them.
    public static let jellyChunkDensity: Float = 7
    /// How brightly a chunk's faces scatter the light that reaches them...
    public static let jellyChunkLight: Float = 0.75
    /// ...wrapped this far past their terminator...
    public static let jellyChunkWrap: Float = 0.35
    /// ...with a small glint where a face catches the key light: strength
    /// and tightness (a Blinn-Phong exponent).
    public static let jellyChunkGlint: Float = 0.35
    public static let jellyChunkGlintPower: Float = 30
    /// Chunks are cloudy: they scatter away what's behind them, hiding
    /// 1 - e^(-this × path) of it (path in core radii), so the desktop shows
    /// round them more than through them.
    public static let jellyChunkCloudiness: Float = 9
    /// How far a chunk's corners are rounded: its faces' normals bend this
    /// share of the way towards the box's middle.
    public static let jellyChunkRounding: Float = 0.35
    /// No part of a chunk ever gets further than this from the middle (core
    /// radii), wherever it is pushed: well inside the surface's lowest
    /// reach (`jellyInnerSurface`).
    public static let jellyChunkReach: Float = 0.72
    /// Rest positions are at least this far apart (core radii), centre to
    /// centre, past both chunks' bounding radii...
    public static let jellyChunkGap: Float = 0.06
    /// ...picked from up to this many tries each, the furthest from the
    /// others if none is clear...
    public static let jellyChunkPlacementTries = 64
    /// ...and no nearer the middle than this share of the room a chunk has,
    /// so they spread through the body rather than bunching in the middle.
    public static let jellyChunkInnermost: Float = 0.35
    /// Each chunk drifts slowly round its rest position, this far (core radii)...
    public static let jellyChunkDrift: Float = 0.05
    /// ...on loops this many cycles per second (each chunk's rate within
    /// this share either way)...
    public static let jellyChunkDriftRate: Float = 0.035
    public static let jellyChunkDriftRateSpread: Float = 0.3
    /// ...each a figure of eight: the cross-wise swing, twice as quick, is
    /// this share of the drift.
    public static let jellyChunkDriftFigure: Float = 0.6
    /// Each chunk tumbles slowly about its own axis, up to this many radians
    /// a second.
    public static let jellyChunkTumble: Float = 0.12
    /// A chunk hangs on a spring to where the body would carry it (ω,
    /// radians per second; ζ), so it lags the body's moves (the spin, a
    /// drag, a click's squash), sways, and settles.
    public static let jellyChunkFrequency: Float = 10.4
    public static let jellyChunkDamping: Float = 0.35
    /// A click shoves every chunk away from where the rock lands (core
    /// radii per second, per unit of the press's share), nearer ones more:
    /// the ones on the far side get this share of it.
    public static let jellyChunkKick: Float = 0.45
    public static let jellyChunkKickFarShare: Float = 0.5
    /// Waves passing over a chunk lift and drop it by this share of the
    /// wave's height (scaled by how deep it hangs).
    public static let jellyChunkWaveCoupling: Float = 0.6
    /// A chunk lagging tilts towards where it's being dragged, this many
    /// radians per core radius of lag.
    public static let jellyChunkLagTilt: Float = 3
    /// The spring is stepped at least this often, per second.
    public static let jellyChunkStepRate: Double = 120
    /// The seed the chunks' sizes, rest positions and tumbles are picked from.
    public static let jellyChunkSeed: UInt64 = 0x6A_656C_6C6F

    /// The lowest the surface can reach (core radii from the middle): the
    /// deepest wave trough, a tower's dip below the surface while it snaps
    /// back, and a valley's moat (its Ricker wavelet dips to e⁻² of its
    /// mound), all at once.
    public static var jellyInnerSurface: Float {
        1 - waveMaxHeight - towerDipLimit - valleyMaxHeight * 0.1353
    }

    /// Physics: a slower, springier magnet than Ferrofluid's (ω, radians per
    /// second; ζ), so a tower rising or snapping back jiggles for a while.
    public static let jellyMagnetFrequency: Float = 7.8
    public static let jellyMagnetDamping: Float = 0.12
    /// Waves: slower and much less damped (γ), and a softer pull back to
    /// round (k), so the body sloshes and wobbles as one.
    public static let jellyWaveSpeed: Float = 0.38
    public static let jellyWaveDamping: Float = 0.9
    public static let jellyWaveStiffness: Float = 3.6
    /// A rock dropped in the jelly squashes the whole body by this share of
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
    public static let urchinMagnetFrequency: Float = 5.4
    public static let urchinMagnetDamping: Float = 0.75
    /// Ripples are slow and muffled: low speed, high damping.
    public static let urchinWaveSpeed: Float = 0.22
    public static let urchinWaveDamping: Float = 6.3
    public static let urchinWaveStiffness: Float = 12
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
    /// Waiting: the tower rattles side to side like a shaken antenna, its
    /// tip swinging across the surface by up to about this many radians...
    public static let waitingRattle: Float = 0.06
    /// ...on irregular noise at about this rate (Hz, plus a quicker half)...
    public static let waitingRattleRate: Double = 9
    /// ...easing in over this many seconds once the wait starts.
    public static let waitingRattleOnset: Double = 0.25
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
    /// ones are softly flattened. One click's crater reaches about 0.14 raw,
    /// so a click on its own fills this budget and one landing on top of a
    /// wobble can only add the headroom left. Raising it fixes that, but it
    /// also moves `jellyInnerSurface` (Jelly's chunks have to shrink with
    /// it) and Cel's ink threshold steps, so it waits for that look work.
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
    public static let bodyWobbleRate: Double = 4.5
    public static let bodyWobbleDecay: Double = 0.2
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
    /// How much wider than `markClearance` a push's falloff reaches, as a
    /// multiple of it: inside that ring a push is weakened towards nothing,
    /// so a click right beside a tower lands softer than one on open
    /// surface. A wide ring here swallows clicks that only come near a
    /// tower, which with a few sessions up is much of the ball.
    public static let markClearanceFade: Float = 1.15

    // MARK: Anticipation (the fluid bristling while a session waits)

    /// Strength grows by this for each waiting session past the first...
    public static let anticipationPerSession: Float = 0.15
    /// ...and by up to this as the longest wait reaches `anticipationFullWait`
    /// seconds...
    public static let anticipationForWait: Float = 0.3
    public static let anticipationFullWait: Double = 300
    /// ...but never past this (1 is one session that has just started waiting).
    public static let anticipationMaxLevel: Float = 1.6
    /// Easing time constants (seconds): the spikes pop up (95% in three of
    /// these, so within 0.3 s) and sink back slower.
    public static let anticipationEaseIn: Double = 0.1
    public static let anticipationEaseOut: Double = 0.45

    /// Bristling: spike sites, one per cell of a cube-sphere grid this many
    /// radians across, jittered inside it (a cellular field fixed to the orb).
    public static let bristleCell: Float = 0.05
    /// A spike's height at level 1, as a share of the core radius (a
    /// tower stands several times taller)...
    public static let bristleHeight: Float = 0.05
    /// ...and its base radius, in object units.
    public static let bristleRadius: Float = 0.02
    /// Sites get a size each between this share and 1.
    public static let bristleMinSize: Float = 0.55
    /// The share of a spike's height that twitches; the rest stands steady.
    public static let bristleTwitch: Float = 0.6
    /// How fast spikes twitch: each mixes two stepped noises, a quick one
    /// at a rate of its own in this range (Hz)...
    public static let bristleQuickRate: ClosedRange<Float> = 6...12
    /// ...and a slower one in this range.
    public static let bristleSlowRate: ClosedRange<Float> = 2.5...5
    /// The share of each step a twitch takes to reach its new height (the
    /// rest it holds): small is a snap, near 1 a smooth sway.
    public static let bristleSnap: Float = 0.3
    /// The flare's power: the profile is (1 - r)^power, so above 1 the base
    /// meets the fluid tangentially and the tip ends in a sharp point.
    public static let bristlePower: Float = 2.2
    /// How much of the sites stand at level 1 (the rest join as the level
    /// grows, all of them at `anticipationMaxLevel`).
    public static let bristleCoverage: Float = 0.85
    /// The swarm: spikes are carried round the orb by this many eddies...
    public static let bristleEddies = 5
    /// ...each this wide (in 1 - cos of the angle from its centre)...
    public static let bristleEddyWidth: Float = 0.35
    /// ...at up to about three quarters of this many radians a second at level 1.
    public static let bristleSwarm: Float = 0.6
    /// The height field over the swarm: noise this many cycles across the
    /// unit sphere, drifting at this many noise units a second...
    public static let bristleFieldScale: Float = 2.2
    public static let bristleFieldDrift: Float = 0.35
    /// ...shading spike heights from this share (a stub) up to full.
    public static let bristleFieldFloor: Float = 0.4
    /// Cel: the ink round each spike, in object units.
    public static let bristleCelInk: Float = 0.005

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

    // MARK: Rendering budget

    /// Icosphere subdivision level. 6 gives about 41k vertices, enough for
    /// tower tips to read as points.
    public static let meshSubdivisions = 6
    /// Cel: poses per second. Every animated value (spin, waves, towers,
    /// raindrops, click ripples) holds each pose for 1/12 s:
    /// "on twos" at 24 fps, for a crisp, hand-animated snap.
    public static let animationStepRate: Double = 12
    /// Cel mixes cadences as hand-drawn animation does (`OrbCadence`): ones
    /// for fast action, where twos would strobe; threes once all is calm.
    /// Poses per second on ones and on threes (twos is `animationStepRate`).
    public static let celOnesRate: Double = 24
    public static let celThreesRate: Double = 8
    /// How fast the orb's own surface may move, in core radii per second,
    /// before a pose of twos would strobe and ones take over — and the lower
    /// one it must drop under to leave them. It's read off the surface
    /// itself (`OrbFluid.fastestSpeed`: the fluid's speed, its fastest
    /// tower, the hand's turn), so the cadence follows the actual movement
    /// rather than a proxy for it: at 24 fps, 1.5 is a point of the surface
    /// crossing about a sixteenth of the ball between frames.
    public static let celFastMove: Float = 1.5
    public static let celFastMoveExit: Float = 0.8
    /// How long a click's rock or a tower's wiggle keeps ones, and the
    /// least ones last once begun, in seconds.
    public static let celBurst: Double = 0.35
    public static let celMinOnes: Double = 0.25
    /// Below this (core radii per second) nothing counts as moving, bar the
    /// automatic spin...
    public static let celCalmMove: Float = 0.05
    /// ...and after this many calm seconds, twos ease to threes.
    public static let celIdleAfter: Double = 4
    /// Cel: frame rate the view ticks at, two frames per pose. Frames that
    /// would repeat a pose skip the GPU, so it costs 12 renders a second. The
    /// tick also drives click-through, so it stays above the pose rate.
    public static let celFramesPerSecond = 24
    /// Frame rate of the always-on, continuous animation (Ferrofluid). Low on
    /// purpose: the orb runs all day on laptops.
    public static let framesPerSecond = 30

    // MARK: Clicked towers

    /// Smallest clickable reach round a tower's axis, in points, so a small
    /// orb's thin towers (and Sea Urchin's spines) stay easy to hit.
    public static let towerHitRadius: Double = 8
    /// A click on a tower swings its tip sideways (on screen) by up to about
    /// this many radians, on a spring that rings down...
    public static let towerWiggle: Float = 0.14
    /// ...at this natural frequency (radians per second; about 2.5 Hz)...
    public static let towerWiggleFrequency: Double = 16
    /// ...and damping ratio: a few springy swings, settled in about 2.4 s.
    public static let towerWiggleDamping: Double = 0.12

    // MARK: Waiting stretch

    /// While its session waits, a tower stretches up to this many times the
    /// height it would otherwise have: its magnet pulls that much harder.
    public static let waitingStretch: Float = 1.6
    /// How fast it stretches once the wait starts, and settles back once
    /// it ends: time constants of the ease, in seconds.
    public static let waitingStretchEaseIn: Double = 0.35
    public static let waitingStretchEaseOut: Double = 0.6
    /// How far past its stretched pull a waiting tower may bounce, as a
    /// fraction of it; softly limited like `towerOvershootLimit`, and less,
    /// so the tallest tower still fits the view.
    public static let waitingOvershootLimit: Float = 0.2

    /// The soft cap on a tower's drawn height at `stretch` (1 unstretched,
    /// `waitingStretch` fully): `towerOvershootLimit` past the strongest pull
    /// unstretched, `waitingOvershootLimit` past the stretched one fully
    /// stretched, eased between, so a wait ending never jumps the cap.
    public static func towerHeightLimit(stretch: Float = 1) -> Float {
        let normal = towerMaxHeight * (1 + towerOvershootLimit)
        let tall = towerMaxHeight * waitingStretch * (1 + waitingOvershootLimit)
        let share = min(max((stretch - 1) / (waitingStretch - 1), 0), 1)
        return normal + (max(tall, normal) - normal) * share
    }
}

/// Where the orb sits inside its square view. Shared by the projection and the
/// click hit-test so the two always agree, at every size preset.
public enum OrbGeometry {
    /// Fraction of the view's half-width that the farthest tower tip reaches.
    public static let viewFill: Float = 0.94
    /// How far out from the core the clickable disc reaches, in core radii:
    /// the whole of `surfaceReach`, so every pixel of the ball the user can
    /// see catches the click. Short of it, a click on the ball's swell — the
    /// rim that moves most — fell through to whatever was behind: no rock,
    /// no wiggle, nothing. Towers are thin, so they pass clicks through.
    public static var hitMargin: Float { surfaceReach }

    /// The farthest anything drawn can get from the centre, in object units
    /// (the core sphere has radius 1): the tallest tower (fully stretched by
    /// a wait, at its softly limited overshoot) on a valley's mound, topped
    /// by the surface's furthest swell (a wave, or the droplet's wobble) and
    /// the tallest spike of any theme, the droplet's whole body shifted as
    /// far as it goes; plus the widest ink outline of any theme, so the orb
    /// keeps its size (and the hit-test its disc) when the theme or fluid
    /// changes.
    public static var maxRadius: Float {
        let tower = OrbLook.towerHeightLimit(stretch: OrbLook.waitingStretch) + OrbLook.valleyMaxHeight
        let outline = OrbTheme.all.map(\.outlineWidth).max() ?? 0
        return 1 + tower + surfaceReach + OrbLook.dropletMaxOffset + outline
    }

    /// How far the ball's own surface is drawn past the core, in core radii:
    /// the widest swell of either fluid (a wave, or the droplet's wobble)
    /// topped by the tallest spike of any theme.
    static let surfaceReach: Float = {
        let spike = (OrbTheme.all.map(\.bristle.height).max() ?? 0) * OrbLook.anticipationMaxLevel
        return max(OrbLook.waveMaxHeight, OrbLook.dropletMaxHeight) + spike
    }()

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
