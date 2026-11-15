/// One complete look for the orb: its body colour, its shading, the motion
/// and physics its fluid follows, and its clock. Each theme has exactly one
/// body colour; the Anthropic-red pin is the only exception, in every theme.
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
        /// Ink outline thickness round a pin, as a fraction of the core radius.
        public var pinOutlineWidth: Float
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

    /// The ink outline's thickness, 0 for a theme without one.
    public var outlineWidth: Float {
        if case .cel(let cel) = shading { return cel.outlineWidth }
        return 0
    }

    // MARK: Themes

    /// The default: a semi-matte orange ferrofluid, moving continuously.
    public static let ferrofluid = OrbTheme(
        id: "ferrofluid", name: "Ferrofluid", color: OrbLook.color, ambient: OrbLook.ambient,
        shading: .smooth(Smooth(roughness: OrbLook.roughness, specularStrength: OrbLook.specularStrength)),
        motion: .standard, stepRate: nil, framesPerSecond: OrbLook.framesPerSecond)

    /// J2 Brand Navy: the ferrofluid's physics in one deep navy, semi-gloss,
    /// with a cool rim light so the silhouette reads on dark desktops too.
    public static let navy = OrbTheme(
        id: "navy", name: "J2 Navy", color: OrbLook.navyColor, ambient: OrbLook.navyAmbient,
        shading: .smooth(Smooth(
            roughness: OrbLook.navyRoughness, specularStrength: OrbLook.navySpecularStrength,
            rimColor: OrbLook.navyRimColor, rimStrength: OrbLook.navyRimStrength, rimPower: OrbLook.navyRimPower)),
        motion: .standard, stepRate: nil, framesPerSecond: OrbLook.framesPerSecond)

    /// The same orange fluid, cel-shaded and animated on twos.
    public static let cel = OrbTheme(
        id: "cel", name: "Cel", color: OrbLook.color, ambient: OrbLook.ambient,
        shading: .cel(Cel(
            bandThresholds: OrbLook.celBandThresholds,
            bandTones: Array(OrbLook.celBandTones.prefix(OrbLook.celBandCount)),
            specularCutoff: OrbLook.celSpecularCutoff, specularTone: OrbLook.celSpecularTone,
            outlineWidth: OrbLook.outlineWidth, pinOutlineWidth: OrbLook.pinOutlineWidth,
            outlineTone: OrbLook.outlineTone, interiorLineThreshold: OrbLook.interiorLineThreshold,
            interiorLineWidth: OrbLook.interiorLineWidth, interiorLineFade: OrbLook.interiorLineFade,
            edgeSoftness: OrbLook.celEdgeSoftness)),
        motion: .standard, stepRate: OrbLook.animationStepRate, framesPerSecond: OrbLook.celFramesPerSecond)

    /// Every theme, in menu order.
    public static let all: [OrbTheme] = [.ferrofluid, .cel, .navy]

    public static let `default` = OrbTheme.ferrofluid

    /// The theme with this id, if there is one.
    public static func named(_ id: String) -> OrbTheme? {
        all.first { $0.id == id }
    }
}

extension OrbTheme.Motion {
    /// The fluid's motion as `OrbLook` and these placeholders set it.
    // PROVISIONAL: "How does the orb look and move?"
    public static let standard = OrbTheme.Motion(
        rotationSpeed: OrbLook.rotationSpeed, magnetFrequency: 6, magnetDamping: 0.14,
        waveSpeed: 0.45, waveDamping: 0.9, waveStiffness: 2)
}

extension OrbTheme: CustomStringConvertible {
    public var description: String { name }
}
