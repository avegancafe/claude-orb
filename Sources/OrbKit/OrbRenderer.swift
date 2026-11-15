import Metal
import simd

/// Must match `struct Uniforms` in the shader source.
struct OrbUniforms {
    var model: simd_float4x4
    var projection: simd_float4x4
    var spike: SIMD4<Float>
    var flankRing: SIMD4<Float>
    var warble: SIMD4<Float>
    var warbleDetail: SIMD4<Float>
    var flow: SIMD4<Float>
    var drop: SIMD4<Float>
    var marks: SIMD4<Float>
    var pin: SIMD4<Float>
    var hover: SIMD4<Float>
    var material: SIMD4<Float>
    var color: SIMD4<Float>
    var lightDir: SIMD4<Float>
    var shading: SIMD4<Float>
    var cel: SIMD4<Float>
    var celThresholds: SIMD4<Float>
    var celTones: SIMD4<Float>
    var outline: SIMD4<Float>
}

/// The shading models the fragment shader knows; must match `shade` there.
enum ShadingModel: Float {
    case smooth = 0
    case cel = 1
}

public enum OrbRendererError: Error {
    case resourceCreationFailed(String)
}

/// Draws the orb with raw Metal. Used both by the on-screen `MTKView` and by
/// the offscreen-render test, so the test exercises the real pipeline,
/// including the runtime shader compile.
public final class OrbRenderer {
    public let device: MTLDevice
    private let pipeline: MTLRenderPipelineState
    private let pinPipeline: MTLRenderPipelineState
    private let outlinePipeline: MTLRenderPipelineState
    private let pinOutlinePipeline: MTLRenderPipelineState
    private let pinVertexBuffer: MTLBuffer
    private let pinIndexBuffer: MTLBuffer
    private let pinIndexCount: Int
    private let depthState: MTLDepthStencilState
    private let positionBuffer: MTLBuffer
    private let indexBuffer: MTLBuffer
    private let indexCount: Int
    private var spikeBases: [SpikeBase]
    /// The look and motion to draw. Can change between frames.
    public var theme: OrbTheme {
        didSet {
            if theme.motion != oldValue.motion { spikeBases = SpikeBase.make(count: OrbLook.spikeCount, motion: theme.motion) }
        }
    }
    /// Peaks and valleys to draw, most recently active first. At most
    /// `OrbLook.maxMarks` are drawn.
    public var marks: [Mark] = []
    /// Rings spreading from under the pointer. Finished ones are skipped.
    public var hoverRings: [HoverRing] = []

    public init(
        device: MTLDevice,
        colorPixelFormat: MTLPixelFormat,
        depthPixelFormat: MTLPixelFormat = .depth32Float,
        sampleCount: Int = 1,
        theme: OrbTheme = .default
    ) throws {
        self.device = device
        self.theme = theme

        let library = try device.makeLibrary(source: orbShaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Orb"
        descriptor.vertexFunction = library.makeFunction(name: "orb_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "orb_fragment")
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        descriptor.depthAttachmentPixelFormat = depthPixelFormat
        descriptor.rasterSampleCount = sampleCount
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.label = "Pins"
        descriptor.vertexFunction = library.makeFunction(name: "pin_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "pin_fragment")
        pinPipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.label = "Pin outlines"
        descriptor.vertexFunction = library.makeFunction(name: "pin_outline_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "ink_fragment")
        pinOutlinePipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.label = "Outline"
        descriptor.vertexFunction = library.makeFunction(name: "orb_outline_vertex")
        outlinePipeline = try device.makeRenderPipelineState(descriptor: descriptor)

        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depthDescriptor) else {
            throw OrbRendererError.resourceCreationFailed("depth state")
        }
        self.depthState = depthState

        let mesh = OrbMesh.icosphere(subdivisions: OrbLook.meshSubdivisions)
        // packed_float3 on the GPU side: three tightly packed floats per vertex.
        let packed = mesh.positions.flatMap { [$0.x, $0.y, $0.z] }
        guard
            let positionBuffer = device.makeBuffer(
                bytes: packed, length: packed.count * MemoryLayout<Float>.stride),
            let indexBuffer = device.makeBuffer(
                bytes: mesh.indices, length: mesh.indices.count * MemoryLayout<UInt32>.stride)
        else { throw OrbRendererError.resourceCreationFailed("mesh buffers") }
        self.positionBuffer = positionBuffer
        self.indexBuffer = indexBuffer
        indexCount = mesh.indices.count

        let pin = OrbMesh.pin()
        guard
            let pinVertexBuffer = device.makeBuffer(
                bytes: pin.vertices, length: pin.vertices.count * MemoryLayout<Float>.stride),
            let pinIndexBuffer = device.makeBuffer(
                bytes: pin.indices, length: pin.indices.count * MemoryLayout<UInt32>.stride)
        else { throw OrbRendererError.resourceCreationFailed("pin buffers") }
        self.pinVertexBuffer = pinVertexBuffer
        self.pinIndexBuffer = pinIndexBuffer
        pinIndexCount = pin.indices.count

        spikeBases = SpikeBase.make(count: OrbLook.spikeCount, motion: theme.motion)
    }

    /// Encodes one frame of the orb into `pass`. The pass should clear to a
    /// colour with alpha 0 so everything around the orb stays transparent.
    /// - Parameters:
    ///   - time: seconds since the animation started; drives spin and warble.
    ///   - aspect: drawable width / height.
    ///   - wallTime: now, in seconds since the reference date, the clock marks'
    ///     kicks are on. Leave it out to use `time` (offscreen renders, tests).
    ///   - spinTime: the clock the rotation runs on, which the app holds still
    ///     while a peek is open. Leave it out to spin with `time`.
    public func encode(
        into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, time: Double, aspect: Float,
        wallTime: Double? = nil, spinTime: Double? = nil
    ) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Orb"
        let drawnMarks = marks.prefix(OrbLook.maxMarks)
        // Per-frame shape data: two entries per spike (body, then tip), then
        // two per drop. Small enough for setVertexBytes (under 4 KB), so no
        // buffer juggling.
        let shape = Self.shapeData(spikes: spikeBases, time: time, dropSpeed: theme.motion.dropSpeed)
        var spikes = shape.data
        let rings = hoverRings.filter { !$0.isOver(at: time) }.suffix(OrbLook.maxHoverRings)
        var hoverData = rings.flatMap { $0.shaderData(at: time) }
        if hoverData.isEmpty { hoverData = [.zero] }
        var uniforms = Self.uniforms(
            time: time, aspect: aspect, spikeCount: spikeBases.count, dropCount: shape.dropCount,
            markCount: drawnMarks.count, hoverCount: rings.count, spinTime: spinTime, theme: theme)
        var pins = OrbPins.instanceData(Array(drawnMarks))
        // Three entries per mark (see `Mark.shaderData`); under 4 KB at the cap.
        // Marks keep wall-clock time: their kicks are when questions were asked.
        var markData = drawnMarks.flatMap { $0.shaderData(at: wallTime ?? time) }
        if markData.isEmpty { markData = [.zero] }
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.none)
        // A tip that ever pokes past the depth range gets flattened instead
        // of cut open into a hole.
        encoder.setDepthClipMode(.clamp)
        encoder.setVertexBuffer(positionBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        encoder.setVertexBytes(&spikes, length: spikes.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setVertexBytes(&markData, length: markData.count * MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.setVertexBytes(&hoverData, length: hoverData.count * MemoryLayout<SIMD4<Float>>.stride, index: 4)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32,
            indexBuffer: indexBuffer, indexBufferOffset: 0)

        // Pins: their own solid geometry, drawn into the same depth buffer so
        // the ball hides the ones behind it. Never displaced by the surface.
        if !pins.isEmpty {
            encoder.setRenderPipelineState(pinPipeline)
            encoder.setVertexBuffer(pinVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBytes(&pins, length: pins.count * MemoryLayout<SIMD4<Float>>.stride, index: 5)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: pinIndexCount, indexType: .uint32,
                indexBuffer: pinIndexBuffer, indexBufferOffset: 0, instanceCount: pins.count)
        }

        // Ink outlines (inverted hulls), for themes that have them: the
        // surfaces again, pushed out along their normals, with the faces
        // towards the viewer culled. Drawn after the solids, so the depth
        // test keeps only the rim sticking out past them.
        guard theme.outlineWidth > 0 else {
            encoder.endEncoding()
            return
        }
        encoder.setCullMode(Self.outlineCullMode)
        encoder.setRenderPipelineState(outlinePipeline)
        encoder.setVertexBuffer(positionBuffer, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32,
            indexBuffer: indexBuffer, indexBufferOffset: 0)
        if !pins.isEmpty {
            encoder.setRenderPipelineState(pinOutlinePipeline)
            encoder.setVertexBuffer(pinVertexBuffer, offset: 0, index: 0)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: pinIndexCount, indexType: .uint32,
                indexBuffer: pinIndexBuffer, indexBufferOffset: 0, instanceCount: pins.count)
        }
        encoder.endEncoding()
    }

    /// Which faces the outline hulls drop: the ones facing the viewer, given
    /// the meshes' winding after the projection (which flips z).
    static let outlineCullMode: MTLCullMode = .back

    /// The orb's own (object-space) direction that points along `direction`
    /// on screen at `time` (+z towards the viewer). For placing anchors where
    /// a test or a snapshot can see them.
    public static func objectDirection(
        forView direction: SIMD3<Float>, time: Double, rotationSpeed: Float = OrbLook.rotationSpeed
    ) -> SIMD3<Float> {
        let model = modelMatrix(spinTime: time, rotationSpeed: rotationSpeed)
        let world = SIMD4<Float>(simd_normalize(direction), 0)
        let object = model.transpose * world  // a rotation: its inverse is its transpose
        return simd_normalize(SIMD3<Float>(object.x, object.y, object.z))
    }

    /// The per-frame shape data the vertex shader reads from buffer 2, and how
    /// many drops it holds.
    static func shapeData(
        spikes: [SpikeBase], time: Double, dropSpeed: Float = OrbLook.dropSpeed
    ) -> (data: [SIMD4<Float>], dropCount: Int) {
        // Drops recent enough that a ring of theirs may have kicked a spike
        // that is still bouncing.
        let longestRingDown = spikes.map(\.spring.ringDownTime).max() ?? 0
        let recentDrops = Drop.landed(from: time - OrbLook.dropLifetime - longestRingDown, to: time)
        let aliveDrops = Drop.alive(at: time)

        var data: [SIMD4<Float>] = []
        data.reserveCapacity(spikes.count * 2 + aliveDrops.count * 2)
        for spike in spikes {
            let state = spike.state(at: time, drops: recentDrops, dropSpeed: dropSpeed)
            data.append(state.body)
            data.append(state.tip)
        }
        for drop in aliveDrops { data += drop.shaderData(at: time, speed: dropSpeed) }
        return (data.isEmpty ? [.zero] : data, aliveDrops.count)
    }

    /// The orb's spin and tilt at `spinTime`: object space to view space.
    static func modelMatrix(spinTime: Double, rotationSpeed: Float = OrbLook.rotationSpeed) -> simd_float4x4 {
        let spin = Float(spinTime.truncatingRemainder(dividingBy: 2 * .pi / Double(rotationSpeed)))
            * rotationSpeed
        return rotationX(OrbLook.axisTilt) * rotationY(spin)
    }

    static func uniforms(
        time: Double, aspect: Float, spikeCount: Int, dropCount: Int, markCount: Int = 0, hoverCount: Int = 0,
        spinTime: Double? = nil, theme: OrbTheme = .default
    ) -> OrbUniforms {
        let motion = theme.motion
        let model = modelMatrix(spinTime: spinTime ?? time, rotationSpeed: motion.rotationSpeed)

        // Orthographic: the farthest spike tip reaches `viewFill` of the view's
        // half-extent along its shorter side. Nearer points get smaller depth.
        let s = OrbGeometry.projectionScale
        let r = OrbGeometry.maxRadius
        let sx = aspect > 1 ? s / aspect : s
        let sy = aspect > 1 ? s : s * aspect
        let projection = simd_float4x4(columns: (
            [sx, 0, 0, 0],
            [0, sy, 0, 0],
            [0, 0, -0.5 / r, 0],
            [0, 0, 0.5, 1]
        ))

        // Keep the time fed to the noise small, so float precision holds up
        // after the app has been running for days.
        let warbleTime = Float(time.truncatingRemainder(dividingBy: 3600))

        // Spikes are only evaluated within this reach of their axis: their
        // widest body, with every width multiplier at its maximum.
        let widestSpike = OrbLook.spikeWidth * (1 + OrbLook.spikeWidthVariation)
            * (1 + OrbLook.spikeWidthBreath) * (1 + OrbLook.flankRingAmount)
        let spikeReachCos = cos(min(2.5 * widestSpike, .pi))

        return OrbUniforms(
            model: model,
            projection: projection,
            spike: [OrbLook.spikeHeight, OrbLook.spikeWidth, OrbLook.spikeTipNarrowness, OrbLook.spikeTipShare],
            flankRing: [
                spikeReachCos, OrbLook.flankRingAmount, 2 * .pi / OrbLook.flankRingLength,
                wavePhase(time: time, speed: motion.flankRingSpeed, length: OrbLook.flankRingLength),
            ],
            warble: [motion.warbleAmplitude, motion.warbleSpeed, OrbLook.warbleScale, warbleTime],
            warbleDetail: [
                Float(OrbLook.warbleOctaves), OrbLook.warbleLacunarity, OrbLook.warbleGain,
                OrbLook.warbleOctaveSpeedup,
            ],
            flow: [OrbLook.warbleWarp, OrbLook.flankWarp, Float(dropCount), OrbLook.flankRingReach],
            drop: [2 * .pi / OrbLook.dropWavelength, 0, 0, 0],
            marks: [
                Float(markCount), 2 * .pi / OrbLook.valleyRippleLength, OrbLook.peakWidth, OrbLook.valleyWidth,
            ],
            pin: SIMD4<Float>(OrbLook.pinColor, 0),
            hover: [Float(hoverCount), OrbLook.hoverRingWidth, 0, 0],
            material: [0, 0, theme.ambient, Float(spikeCount)],
            color: SIMD4<Float>(theme.color, 1),
            lightDir: SIMD4<Float>(simd_normalize(OrbLook.lightDirection), 0),
            shading: [0, 0, 0, 0], cel: .zero, celThresholds: .zero, celTones: .zero, outline: .zero
        ).with(shading: theme.shading)
    }

    /// Up to four values, the rest filled with `filler`.
    static func padded(_ values: [Float], with filler: Float) -> SIMD4<Float> {
        var out = SIMD4<Float>(repeating: filler)
        for (i, v) in values.prefix(4).enumerated() { out[i] = v }
        return out
    }

    /// Phase, in 0..<2π, of a wave with crests `length` apart travelling at
    /// `speed`. Worked out in double and wrapped, so the wave never jumps
    /// however long the app runs.
    static func wavePhase(time: Double, speed: Float, length: Float) -> Float {
        let cycles = time * Double(speed) / Double(length)
        return Float((cycles - cycles.rounded(.down)) * 2 * .pi)
    }
}

extension OrbUniforms {
    /// These uniforms with a theme's shading model and its parameters filled in.
    func with(shading: OrbTheme.Shading) -> OrbUniforms {
        var u = self
        switch shading {
        case .smooth(let smooth):
            u.shading = [ShadingModel.smooth.rawValue, smooth.roughness, smooth.specularStrength, 0]
        case .cel(let cel):
            u.shading = [ShadingModel.cel.rawValue, 0, 0, 0]
            u.cel = [Float(cel.bandCount), cel.specularCutoff, cel.specularTone, cel.outlineTone]
            u.celThresholds = OrbRenderer.padded(cel.bandThresholds, with: 2)
            u.celTones = OrbRenderer.padded(cel.bandTones, with: 1)
            u.outline = [cel.outlineWidth, cel.pinOutlineWidth, 0, 0]
        }
        return u
    }
}

// MARK: - Spike motion

/// One spike's resting direction, its fixed size and lean, its spring, and
/// the fixed random phases that make it sway and wobble on its own rhythm, so
/// the orb moves like liquid rather than pulsing in lockstep.
struct SpikeBase {
    var direction: SIMD3<Float>
    /// Two tangent axes to sway along.
    var tangentA: SIMD3<Float>
    var tangentB: SIMD3<Float>
    /// Phases and rates for sway (x, y), width breathing (z) and tip wobble (w).
    var phases: SIMD4<Float>
    var rates: SIMD4<Float>
    /// Fixed multipliers on the average height and width.
    var heightScale: Float
    var widthScale: Float
    /// Fixed tangent offset of the tip from the body's axis, in radians.
    var lean: SIMD3<Float>
    /// The magnet's pull: how this spike bounces when kicked.
    var spring: Spring
    /// When this spike gets kicked on its own.
    var kicks: KickSchedule

    static func make(count: Int, motion: OrbTheme.Motion = .standard) -> [SpikeBase] {
        var rng = SplitMix64(seed: 0x0_11_C1D)
        func signed4() -> SIMD4<Float> {
            SIMD4<Float>(rng.nextSigned(), rng.nextSigned(), rng.nextSigned(), rng.nextSigned())
        }
        return OrbMesh.spikeDirections(count: count).map { d in
            let helper: SIMD3<Float> = abs(d.y) < 0.99 ? [0, 1, 0] : [1, 0, 0]
            let a = simd_normalize(simd_cross(d, helper))
            let b = simd_cross(d, a)
            let phases = signed4() * .pi
            // Rates between 0.6x and 1.4x, so no two spikes stay in step.
            let rates = signed4() * 0.4 + 1
            let heightScale = 1 + OrbLook.spikeHeightVariation * rng.nextSigned()
            let widthScale = 1 + OrbLook.spikeWidthVariation * rng.nextSigned()
            let leanAngle = rng.nextSigned() * .pi
            let lean = (a * cos(leanAngle) + b * sin(leanAngle)) * OrbLook.spikeTipLean
            let spring = Spring(
                frequency: Double(motion.spikeBounceFrequency * (1 + OrbLook.spikeBounceFrequencySpread * rng.nextSigned())),
                damping: Double(motion.spikeBounceDamping * (1 + OrbLook.spikeBounceDampingSpread * rng.nextSigned())))
            let kicks = KickSchedule(
                interval: OrbLook.spikeKickInterval * Double(1 + 0.3 * rng.nextSigned()),
                irregularity: OrbLook.spikeKickIrregularity,
                strength: Double(OrbLook.spikeKickStrength),
                seed: rng.next())
            return SpikeBase(
                direction: d, tangentA: a, tangentB: b, phases: phases, rates: rates,
                heightScale: heightScale, widthScale: widthScale, lean: lean, spring: spring, kicks: kicks)
        }
    }

    /// The kicks still ringing at `time`: its own, plus one each time a drop's
    /// ring has passed under it.
    func recentKicks(at time: Double, drops: [Drop], dropSpeed: Float = OrbLook.dropSpeed) -> [Kick] {
        let since = time - spring.ringDownTime
        var all = kicks.kicks(from: since, to: time)
        for drop in drops {
            let distance = Double(acos(min(max(simd_dot(direction, drop.centre), -1), 1)))
            let reachedAfter = distance / Double(dropSpeed)
            let reached = drop.time + reachedAfter
            guard reached >= since, reached <= time else { continue }
            let ring = Drop.amplitude(age: reachedAfter) / Double(OrbLook.dropAmplitude)
            if ring > 0 { all.append(Kick(time: reached, strength: Double(OrbLook.spikeRingKickStrength) * ring)) }
        }
        return all
    }

    /// At `time`: the body's direction (xyz) and height multiplier (w), and the
    /// tip's direction (xyz) and the spike's width multiplier (w).
    func state(
        at time: Double, drops: [Drop] = [], dropSpeed: Float = OrbLook.dropSpeed
    ) -> (body: SIMD4<Float>, tip: SIMD4<Float>) {
        // Wrap time so the sines keep full float precision on long runs.
        let t = Float(time.truncatingRemainder(dividingBy: 10_000)) * OrbLook.spikeMotionSpeed
        let x = rates * t + phases
        let sway = (tangentA * sin(x.x) + tangentB * sin(x.y * 1.3)) * OrbLook.spikeSway
        let bodyDirection = simd_normalize(direction + sway)

        let width = widthScale * (1 + OrbLook.spikeWidthBreath * sin(x.z))
        let wobble = (tangentA * sin(x.w * 1.1) + tangentB * sin(x.w * 0.8 + 1.9)) * OrbLook.spikeTipWobble
        let tipDirection = simd_normalize(bodyDirection + lean + wobble)

        let bounce = Float(spring.displacement(
            at: time, kicks: recentKicks(at: time, drops: drops, dropSpeed: dropSpeed), limit: Double(OrbLook.spikeBounceLimit)))
        return (SIMD4<Float>(bodyDirection, heightScale * (1 + bounce)), SIMD4<Float>(tipDirection, width))
    }
}

// MARK: - Offscreen rendering

extension OrbRenderer {
    /// Renders one frame into a new BGRA8 texture that the CPU can read, with a
    /// fully transparent background. Used by the offscreen-render test.
    public func renderOffscreen(
        width: Int, height: Int, time: Double, wallTime: Double? = nil, spinTime: Double? = nil
    ) throws -> MTLTexture {
        let colorDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        colorDescriptor.usage = [.renderTarget]
        colorDescriptor.storageMode = .managed
        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthDescriptor.usage = [.renderTarget]
        depthDescriptor.storageMode = .private

        guard
            let color = device.makeTexture(descriptor: colorDescriptor),
            let depth = device.makeTexture(descriptor: depthDescriptor),
            let queue = device.makeCommandQueue(),
            let commandBuffer = queue.makeCommandBuffer()
        else { throw OrbRendererError.resourceCreationFailed("offscreen targets") }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .dontCare
        pass.depthAttachment.clearDepth = 1

        encode(
            into: commandBuffer, pass: pass, time: time, aspect: Float(width) / Float(height),
            wallTime: wallTime, spinTime: spinTime)
        if let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.synchronize(resource: color)
            blit.endEncoding()
        }
        commandBuffer.commit()
        commandBuffer.waitUntilCompleted()
        if let error = commandBuffer.error { throw error }
        return color
    }
}

// MARK: - Matrices

private func rotationX(_ a: Float) -> simd_float4x4 {
    simd_float4x4(columns: (
        [1, 0, 0, 0],
        [0, cos(a), sin(a), 0],
        [0, -sin(a), cos(a), 0],
        [0, 0, 0, 1]
    ))
}

private func rotationY(_ a: Float) -> simd_float4x4 {
    simd_float4x4(columns: (
        [cos(a), 0, -sin(a), 0],
        [0, 1, 0, 0],
        [sin(a), 0, cos(a), 0],
        [0, 0, 0, 1]
    ))
}
