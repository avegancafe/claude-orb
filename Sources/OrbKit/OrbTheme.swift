/// One complete look for the orb: its body colour, its shading, the motion
/// and physics its fluid follows, and its clock. Each theme has exactly one
/// body colour, with no exception: light may tint the shading, but never adds
/// a second body colour.
///
/// Adding a theme is a contained change: a new `static let` here, listed in
/// `all`, built from values in `OrbLook`. A new kind of shading also needs a
/// `Shading` case and a matching branch in the fragment shader's `shade`.
public struct OrbTheme: Equatable, Identifiable, Sendable {
    /// How the surface is lit.
    public enum Shading: Equatable, Sendable {
        /// Soft wrapped diffuse and a broad, faint highlight: semi-matte.
        case smooth(Smooth)
        /// Hard bands of the body colour, a hard-edged highlight and an ink outline.
        case cel(Cel)
        /// See-through red jello with chunks suspended in it.
        case jelly(Jelly)
        /// A risograph print: one ink in halftone dots on paper of the same
        /// colour, lit by drifting underwater caustics.
        case urchin(Urchin)
        /// A black mirror: a reflected studio weighted by fresnel, and a
        /// tight glint. Ferrofluid.
        case gloss(Gloss)
    }

    /// Glossy black, like real ferrofluid: nearly all of its look is the
    /// studio it reflects (a sky/ground gradient and two softboxes), dark
    /// facing the viewer and bright towards the edges. Every value is from
    /// `OrbLook`; the reflections are neutral, so the body keeps one colour.
    public struct Gloss: Equatable, Sendable {
        public var fresnelBase: Float = OrbLook.ferrofluidFresnelBase
        public var groundLevel: Float = OrbLook.ferrofluidGroundLevel
        public var skyLevel: Float = OrbLook.ferrofluidSkyLevel
        public var horizon: ClosedRange<Float> = OrbLook.ferrofluidHorizon
        public var softboxEdge: ClosedRange<Float> = OrbLook.ferrofluidSoftboxEdge
        public var softboxLevel: Float = OrbLook.ferrofluidSoftboxLevel
        public var fillEdge: ClosedRange<Float> = OrbLook.ferrofluidFillEdge
        public var fillLevel: Float = OrbLook.ferrofluidFillLevel
        public var glintStrength: Float = OrbLook.ferrofluidGlintStrength
        public var glintShininess: Float = OrbLook.ferrofluidGlintShininess
        /// The white outline round the silhouette: width in points (0 for
        /// none), brightness, and the widest it may get in core radii.
        public var outlinePoints: Float = OrbLook.ferrofluidOutlinePoints
        public var outlineLevel: Float = OrbLook.ferrofluidOutlineLevel
        public var outlineMaxWidth: Float = OrbLook.ferrofluidOutlineMaxWidth

        public init() {}
    }

    /// See-through red jello: light absorbed along its path through the
    /// body, a clear, bright fresnel rim, a wet highlight, and chunks of
    /// firmer gelatin hanging inside. Every value is from `OrbLook`.
    public struct Jelly: Equatable, Sendable {
        /// Reference paths of absorption per core radius travelled.
        public var absorption: Float = OrbLook.jellyAbsorption
        /// 0 dims the desktop by green and blue's absorption; 1 by the mean.
        public var seeThrough: Float = OrbLook.jellySeeThrough
        /// The backdrop brightness the red let through is drawn against.
        public var backdropLevel: Float = OrbLook.jellyBackdropLevel
        /// How brightly the jello glows its colour from light scattered inside.
        public var scatter: Float = OrbLook.jellyScatter
        public var wrap: Float = OrbLook.jellyWrap
        public var refractiveIndex: Float = OrbLook.jellyRefractiveIndex
        /// How much of the absorbing path follows the bent ray, not the straight one.
        public var refractedPathShare: Float = OrbLook.jellyRefractedPathShare
        /// Schlick's F0: the reflection facing the viewer.
        public var fresnelBase: Float = OrbLook.jellyFresnelBase
        /// The reflected room's brightness below and above the horizon.
        public var groundLevel: Float = OrbLook.jellyGroundLevel
        public var skyLevel: Float = OrbLook.jellySkyLevel
        public var specularStrength: Float = OrbLook.jellySpecularStrength
        public var shininess: Float = OrbLook.jellyShininess
        public var sheen: Float = OrbLook.jellySheen
        public var sheenPower: Float = OrbLook.jellySheenPower
        /// Where the reflected room turns from ground to sky.
        public var horizon: ClosedRange<Float> = OrbLook.jellyHorizon
        /// Path through a tower standing past the core, and how far out it
        /// takes to reach it.
        public var towerPath: Float = OrbLook.jellyTowerPath
        public var towerPathRamp: Float = OrbLook.jellyTowerPathRamp
        /// The caustic glow opposite the light: strength, tightness, lift
        /// towards white, and its shimmer (share; cycles per second).
        public var causticStrength: Float = OrbLook.jellyCausticStrength
        public var causticPower: Float = OrbLook.jellyCausticPower
        public var causticLift: Float = OrbLook.jellyCausticLift
        public var causticShimmer: Float = OrbLook.jellyCausticShimmer
        public var causticRate: Float = OrbLook.jellyCausticRate
        public var causticBand: ClosedRange<Float> = OrbLook.jellyCausticBand
        public var causticFade: ClosedRange<Float> = OrbLook.jellyCausticFade
        public var causticShimmerScale: Float = OrbLook.jellyCausticShimmerScale
        /// The chunks hanging inside: their look and how they move.
        public var chunks: JellyChunks.Style = .standard

        public init() {}
    }

    public struct Urchin: Equatable, Sendable {
        public var paperLift: Float
        public var paperGrain: Float
        /// Halftone cell, as a fraction of the view's height where the orb
        /// faces the viewer. The dots are printed on the orb and turn with it.
        public var dotCell: Float
        /// The smallest dot cell, in pixels.
        public var minDotPixels: Float
        public var grain: Float
        public var causticStrength: Float
        public var causticScale: Float
        public var causticSpeed: Float
        public var causticSharpness: Float
        public var wrap: Float
        public var fog: Float
        public var depthDarkening: Float
        public var specularStrength: Float
        /// The light's level before the caustics are added.
        public var lightLevel: Float
        public var inkGamma: Float
        public var keyLine: Float
        public var misregistration: SIMD2<Float>
        /// Bubbles rising from working towers' feet.
        public var bubbles: Bubbles
        /// The bubble's ink ring, as a share of its radius.
        public var bubbleRing: Float
    }

    public struct Smooth: Equatable, Sendable {
        /// 0 is glossy, 1 is fully matte. Drives the highlight's spread.
        public var roughness: Float
        /// Strength of the soft highlight.
        public var specularStrength: Float
        /// Tint of the fresnel rim light round the silhouette (light, not a
        /// body colour).
        public var rimColor: SIMD3<Float> = .zero
        /// The rim light's brightness at the very edge; 0 for none.
        public var rimStrength: Float = 0
        /// The rim's fresnel falloff: higher is a thinner band.
        public var rimPower: Float = 3
    }

    public struct Cel: Equatable, Sendable {
        /// Light levels (0...1) where each band after the first begins, rising.
        public var bandThresholds: [Float]
        /// Each band's brightness as a multiplier on the body colour, darkest
        /// first. Its count is the band count (1...4).
        public var bandTones: [Float]
        /// The hard highlight shows where the half-vector's cosine tops this.
        public var specularCutoff: Float
        /// How far the highlight lifts the body colour towards white, 0...1.
        public var specularTone: Float
        /// Ink outline thickness round the orb, as a fraction of the core radius.
        public var outlineWidth: Float
        /// The ink's brightness, as a multiplier on the body colour.
        public var outlineTone: Float
        /// How far an edge must stand in front of the surface behind it to get
        /// an interior line, as a fraction of the core radius. Higher, fewer.
        public var interiorLineThreshold: Float
        /// Interior lines' thickness, as a fraction of the core radius.
        public var interiorLineWidth: Float
        /// Extra depth gap over which interior lines ease in.
        public var interiorLineFade: Float
        /// Half-width of band and highlight edges, in pixels' worth of change.
        public var edgeSoftness: Float

        /// The bands the shader draws: 1...4.
        public var bandCount: Int { min(max(bandTones.count, 1), 4) }
    }

    /// The fluid's motion and physics.
    public struct Motion: Equatable, Sendable {
        /// Spin around the orb's own axis, in radians per second.
        public var rotationSpeed: Float
        /// Magnets' average spring frequency (ω), in radians per second: how
        /// fast towers bob.
        public var magnetFrequency: Float
        /// Magnets' damping ratio (ζ): lower rings longer, 1 doesn't bounce.
        public var magnetDamping: Float
        /// Wave speed c, in radians of the sphere per second.
        public var waveSpeed: Float
        /// Wave damping γ, per second: how fast the waves die away.
        public var waveDamping: Float
        /// Wave stiffness k, per second squared: how hard the surface is
        /// pulled back to round, so long swells settle too.
        public var waveStiffness: Float
        /// A slow current: how far each tower's tip sways to and fro, in
        /// radians; 0 for none. Each tower sways out of step with the others.
        public var currentSway: Float = 0
        /// The current's sways per second.
        public var currentRate: Float = 0
        /// Raindrops: on average this many seconds apart.
        public var raindropInterval: Double = OrbLook.raindropInterval
        /// Raindrops: how hard each pushes the surface down (core radii per second).
        public var raindropStrength: Float = OrbLook.raindropStrength
        /// Clicks: how hard a full-strength click pushes (core radii per second).
        public var clickStrength: Float = OrbLook.clickStrength
        /// Clicks: seconds between a burst's pulses, long enough for each to
        /// leave its own ring in this fluid. A whole number of animation steps.
        public var clickPulseGap: Double = OrbLook.clickPulseGap
        /// Clicks: how much a rock's impact squashes the whole body, which
        /// then wobbles back (a share of the radius per unit of the press's
        /// share); 0 for a body that doesn't.
        public var clickBodyWobble: Float = 0
        /// The body's wobble back from that squash: its frequency (Hz) and
        /// how fast it dies away (seconds, 1/e).
        public var bodyWobbleRate: Double = OrbLook.bodyWobbleRate
        public var bodyWobbleDecay: Double = OrbLook.bodyWobbleDecay
        /// Turning the orb by hand: how hard its angular acceleration sloshes
        /// the fluid, how far towers' tips lag behind, and the lag spring's
        /// frequency and damping (see `OrbLook.spinSlosh`, `towerLag*`).
        public var slosh: Float = OrbLook.spinSlosh
        public var towerLag: Float = OrbLook.towerLagGain
        public var towerLagFrequency: Float = OrbLook.towerLagFrequency
        public var towerLagDamping: Float = OrbLook.towerLagDamping
    }

    /// Stable name, kept in the settings.
    public var id: String
    /// Name in the menu.
    public var name: String
    /// The theme's one body colour (non-linear RGB, 0...1).
    public var color: SIMD3<Float>
    /// Share of the lighting that comes from the ambient fill.
    public var ambient: Float
    public var shading: Shading
    public var motion: Motion
    /// Poses per second when the theme animates in held steps (12 is "on
    /// twos" at 24 fps); nil for continuous motion.
    public var stepRate: Double?
    /// How often the view ticks.
    public var framesPerSecond: Int
    /// How wide towers are, as a multiple of `OrbLook.towerWidth`.
    public var towerWidthScale: Float = 1
    /// How the fluid bristles while a session waits (`Bristle`).
    public var bristle: Bristle.Style = .ferrofluid

    /// The ink outline's thickness at its widest, 0 for a theme without one.
    public var outlineWidth: Float {
        switch shading {
        case .cel(let cel): return cel.outlineWidth
        // Set in points, so its width in core radii depends on the orb's
        // size; this is the most it can be.
        case .gloss(let gloss): return gloss.outlinePoints > 0 ? gloss.outlineMaxWidth : 0
        default: return 0
        }
    }

    /// Whether the theme draws ink hulls (an outline round the orb).
    public var hasInk: Bool { outlineWidth > 0 }

    // MARK: Themes

    /// The default: glossy black ferrofluid, like the real thing, moving
    /// continuously.
    public static let ferrofluid = OrbTheme(
        id: "ferrofluid", name: "Ferrofluid", color: OrbLook.ferrofluidColor, ambient: OrbLook.ferrofluidAmbient,
        shading: .gloss(Gloss()),
        motion: .standard, stepRate: nil, framesPerSecond: OrbLook.framesPerSecond)

    /// J2 Brand Navy: the ferrofluid's physics in one deep navy, semi-gloss,
    /// with a cool rim light so the silhouette reads on dark desktops too.
    public static let navy = OrbTheme(
        id: "navy", name: "J2 Navy", color: OrbLook.navyColor, ambient: OrbLook.navyAmbient,
        shading: .smooth(Smooth(
            roughness: OrbLook.navyRoughness, specularStrength: OrbLook.navySpecularStrength,
            rimColor: OrbLook.navyRimColor, rimStrength: OrbLook.navyRimStrength, rimPower: OrbLook.navyRimPower)),
        motion: .navy, stepRate: nil, framesPerSecond: OrbLook.framesPerSecond, bristle: .navy)

    /// The same orange fluid, cel-shaded and animated on twos.
    public static let cel = OrbTheme(
        id: "cel", name: "Cel", color: OrbLook.color, ambient: OrbLook.ambient,
        shading: .cel(Cel(
            bandThresholds: OrbLook.celBandThresholds,
            bandTones: Array(OrbLook.celBandTones.prefix(OrbLook.celBandCount)),
            specularCutoff: OrbLook.celSpecularCutoff, specularTone: OrbLook.celSpecularTone,
            outlineWidth: OrbLook.outlineWidth,
            outlineTone: OrbLook.outlineTone, interiorLineThreshold: OrbLook.interiorLineThreshold,
            interiorLineWidth: OrbLook.interiorLineWidth, interiorLineFade: OrbLook.interiorLineFade,
            edgeSoftness: OrbLook.celEdgeSoftness)),
        motion: .cel, stepRate: OrbLook.animationStepRate, framesPerSecond: OrbLook.celFramesPerSecond,
        bristle: .cel)

    /// See-through red jello with a few chunks of firmer gelatin hanging in
    /// it, over soft, jiggly physics. No ink: its edges are clear and bright.
    public static let jelly = OrbTheme(
        id: "jelly", name: "Jelly", color: OrbLook.jellyColor, ambient: OrbLook.jellyAmbient,
        shading: .jelly(Jelly()),
        motion: .jelly, stepRate: nil, framesPerSecond: OrbLook.framesPerSecond, bristle: .jelly)

    /// Whether the body lets the desktop show through (alpha below 1 inside
    /// the silhouette). Hit-testing never looks at alpha: the ball's disc
    /// catches clicks either way.
    public var isTranslucent: Bool {
        if case .jelly = shading { return true }
        return false
    }

    /// A deep-violet sea urchin, printed: risograph halftone over drifting
    /// underwater caustics.
    public static let urchin = OrbTheme(
        id: "urchin", name: "Sea Urchin", color: OrbLook.urchinColor, ambient: OrbLook.urchinAmbient,
        shading: .urchin(Urchin(
            paperLift: OrbLook.urchinPaperLift, paperGrain: OrbLook.urchinPaperGrain, dotCell: OrbLook.urchinDotCell, minDotPixels: OrbLook.urchinMinDotPixels,
            grain: OrbLook.urchinGrain,
            causticStrength: OrbLook.urchinCausticStrength, causticScale: OrbLook.urchinCausticScale,
            causticSpeed: OrbLook.urchinCausticSpeed, causticSharpness: OrbLook.urchinCausticSharpness,
            wrap: OrbLook.urchinWrap, fog: OrbLook.urchinFog, depthDarkening: OrbLook.urchinDepthDarkening,
            specularStrength: OrbLook.urchinSpecularStrength, lightLevel: OrbLook.urchinLightLevel, inkGamma: OrbLook.urchinInkGamma,
            keyLine: OrbLook.urchinKeyLine, misregistration: OrbLook.urchinMisregistration,
            bubbles: Bubbles(
                interval: OrbLook.urchinBubbleInterval, irregularity: OrbLook.urchinBubbleIrregularity,
                lifetime: OrbLook.urchinBubbleLifetime, terminalSpeed: OrbLook.urchinBubbleSpeed,
                dragTime: OrbLook.urchinBubbleDragTime, wobble: OrbLook.urchinBubbleWobble,
                wobbleRate: OrbLook.urchinBubbleWobbleRate, radius: OrbLook.urchinBubbleRadius,
                growth: OrbLook.urchinBubbleGrowth, minFacing: OrbLook.urchinBubbleMinFacing),
            bubbleRing: OrbLook.urchinBubbleRing)),
        motion: .urchin, stepRate: nil, framesPerSecond: OrbLook.framesPerSecond,
        towerWidthScale: OrbLook.urchinSpineWidthScale, bristle: .urchin)

    /// Every theme, in menu order.
    public static let all: [OrbTheme] = [.ferrofluid, .cel, .navy, .jelly, .urchin]

    public static let `default` = OrbTheme.ferrofluid

    /// The theme with this id, if there is one.
    public static func named(_ id: String) -> OrbTheme? {
        all.first { $0.id == id }
    }
}

extension OrbTheme.Motion {
    /// The fluid's motion as `OrbLook` and these placeholders set it.
    ///
    /// Every theme's towers, waves and wobbles settle about three times
    /// faster than they first did (`SnappierMotionTests`): a magnet's ζω and
    /// a wave's γ roughly tripled, its ω and k raised with them so it still
    /// bounces and sloshes rather than oozing to rest. Each theme kept its
    /// place relative to the others.
    // PROVISIONAL: "How does the orb look and move?"
    public static let standard = OrbTheme.Motion(
        rotationSpeed: OrbLook.rotationSpeed, magnetFrequency: 10.4, magnetDamping: 0.24,
        waveSpeed: 0.45, waveDamping: 2.4, waveStiffness: 6)

    /// Cel: the standard fluid, with raindrops a little rarer and firmer and
    /// clicks firmer, so each ripple crosses a band edge and reads on twos.
    public static let cel: OrbTheme.Motion = {
        var m = OrbTheme.Motion.standard
        m.raindropInterval = 6.5
        m.raindropStrength = OrbLook.raindropStrength * 1.3
        m.clickStrength = OrbLook.clickStrength * 1.4
        return m
    }()

    /// J2 Navy: the standard fluid; its glossier surface and rim light show
    /// small ripples clearly, so drops and clicks push a little softer.
    public static let navy: OrbTheme.Motion = {
        var m = OrbTheme.Motion.standard
        m.raindropStrength = OrbLook.raindropStrength * 0.8
        m.clickStrength = OrbLook.clickStrength * 0.85
        return m
    }()

    /// Soft-body jiggle: towers wobble like jelly stalks, slow to settle, and
    /// the whole body sloshes after them.
    public static let jelly = OrbTheme.Motion(
        rotationSpeed: OrbLook.rotationSpeed, magnetFrequency: OrbLook.jellyMagnetFrequency,
        magnetDamping: OrbLook.jellyMagnetDamping, waveSpeed: OrbLook.jellyWaveSpeed,
        waveDamping: OrbLook.jellyWaveDamping, waveStiffness: OrbLook.jellyWaveStiffness,
        // Jelly, slow to settle: a light touch goes a long way.
        raindropInterval: 5, raindropStrength: OrbLook.raindropStrength * 0.7,
        clickStrength: OrbLook.clickStrength * 0.75, clickBodyWobble: OrbLook.jellyClickWobble,
        // Turned by hand its towers lag and wobble on a soft, bouncy spring;
        // its loose fluid sloshes long enough at the standard push.
        slosh: OrbLook.spinSlosh, towerLag: OrbLook.towerLagGain * 1.5,
        towerLagFrequency: 3.5, towerLagDamping: 0.12)

    /// Underwater: heavy fluid drag, so towers (spines) move slowly and barely
    /// overshoot, sway in a slow current out of step, and ripples are slow
    /// and muffled.
    public static let urchin = OrbTheme.Motion(
        rotationSpeed: OrbLook.urchinRotationSpeed, magnetFrequency: OrbLook.urchinMagnetFrequency,
        magnetDamping: OrbLook.urchinMagnetDamping, waveSpeed: OrbLook.urchinWaveSpeed,
        waveDamping: OrbLook.urchinWaveDamping, waveStiffness: OrbLook.urchinWaveStiffness,
        currentSway: OrbLook.urchinCurrentSway, currentRate: OrbLook.urchinCurrentRate,
        // Underwater, the "rain" is the odd drifting bump: rarer, and muffled
        // by the heavy fluid, so it pushes harder to show at all.
        raindropInterval: 7, raindropStrength: OrbLook.raindropStrength * 1.4,
        clickStrength: OrbLook.clickStrength * 1.3, clickPulseGap: OrbLook.urchinClickPulseGap,
        // Heavy and slow underwater: a turn barely stirs it, and spines drag back.
        slosh: OrbLook.spinSlosh * 0.5, towerLag: OrbLook.towerLagGain * 0.6,
        towerLagFrequency: 2, towerLagDamping: 0.9)
}

extension OrbTheme: CustomStringConvertible {
    public var description: String { name }
}
