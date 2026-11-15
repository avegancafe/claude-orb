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
        /// Warble height, as a fraction of the core radius.
        public var warbleAmplitude: Float
        /// How fast the warble churns.
        public var warbleSpeed: Float
        /// How much weaker each finer warble layer is.
        public var warbleGain: Float
        /// Rings of bulge running up each spike, as a fraction of its width.
        public var flankRingAmount: Float
        /// Spikes' average bounce frequency (ω), in radians per second.
        public var spikeBounceFrequency: Float
        /// Spikes' average damping ratio (ζ).
        public var spikeBounceDamping: Float
        /// How fast drop rings spread, in radians per second.
        public var dropSpeed: Float
        /// How fast flank rings climb the spikes, in radians per second.
        public var flankRingSpeed: Float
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
        motion: .calmed, stepRate: OrbLook.animationStepRate, framesPerSecond: OrbLook.celFramesPerSecond)

    /// Every theme, in menu order.
    public static let all: [OrbTheme] = [.ferrofluid, .cel]

    public static let `default` = OrbTheme.ferrofluid

    /// The theme with this id, if there is one.
    public static func named(_ id: String) -> OrbTheme? {
        all.first { $0.id == id }
    }
}

extension OrbTheme.Motion {
    /// The fluid's motion as `OrbLook` sets it.
    public static let standard = OrbTheme.Motion(
        rotationSpeed: OrbLook.rotationSpeed, warbleAmplitude: OrbLook.warbleAmplitude,
        warbleSpeed: OrbLook.warbleSpeed, warbleGain: OrbLook.warbleGain, flankRingAmount: OrbLook.flankRingAmount,
        spikeBounceFrequency: OrbLook.spikeBounceFrequency, spikeBounceDamping: OrbLook.spikeBounceDamping,
        dropSpeed: OrbLook.dropSpeed, flankRingSpeed: OrbLook.flankRingSpeed)

    /// The standard motion with its fine detail damped, for Cel: on twos,
    /// small fast motion reads as noise.
    public static let calmed: OrbTheme.Motion = {
        var m = OrbTheme.Motion.standard
        m.warbleAmplitude = OrbLook.celWarbleAmplitude
        m.warbleGain = OrbLook.celWarbleGain
        m.flankRingAmount = OrbLook.celFlankRingAmount
        return m
    }()
}

extension OrbTheme: CustomStringConvertible {
    public var description: String { name }
}
