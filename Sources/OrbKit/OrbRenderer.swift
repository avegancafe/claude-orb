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
    var wave: SIMD4<Float>
    var marks: SIMD4<Float>
    var material: SIMD4<Float>
    var color: SIMD4<Float>
    var lightDir: SIMD4<Float>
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
    private let depthState: MTLDepthStencilState
    private let positionBuffer: MTLBuffer
    private let indexBuffer: MTLBuffer
    private let indexCount: Int
    private let spikeBases: [SpikeBase]
    private let waveSources: [WaveSource]
    /// Peaks and valleys to draw, most recently active first. At most
    /// `OrbLook.maxMarks` are drawn.
    public var marks: [Mark] = []

    public init(
        device: MTLDevice,
        colorPixelFormat: MTLPixelFormat,
        depthPixelFormat: MTLPixelFormat = .depth32Float,
        sampleCount: Int = 1
    ) throws {
        self.device = device

        let library = try device.makeLibrary(source: orbShaderSource, options: nil)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "Orb"
        descriptor.vertexFunction = library.makeFunction(name: "orb_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "orb_fragment")
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        descriptor.depthAttachmentPixelFormat = depthPixelFormat
        descriptor.rasterSampleCount = sampleCount
        pipeline = try device.makeRenderPipelineState(descriptor: descriptor)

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

        spikeBases = SpikeBase.make(count: OrbLook.spikeCount)
        waveSources = WaveSource.make(count: min(OrbLook.waveSourceCount, OrbLook.maxWaveSources))
    }

    /// Encodes one frame of the orb into `pass`. The pass should clear to a
    /// colour with alpha 0 so everything around the orb stays transparent.
    /// - Parameters:
    ///   - time: seconds since the animation started; drives spin and warble.
    ///   - aspect: drawable width / height.
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, time: Double, aspect: Float) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Orb"
        let drawnMarks = marks.prefix(OrbLook.maxMarks)
        var uniforms = Self.uniforms(
            time: time, aspect: aspect, spikeCount: spikeBases.count, waveSourceCount: waveSources.count,
            markCount: drawnMarks.count)
        // Per-frame shape data: two entries per spike (body, then tip), then
        // one per wave source. Small enough for setVertexBytes (under 4 KB),
        // so no buffer juggling.
        var spikes = Self.shapeData(spikes: spikeBases, waveSources: waveSources, time: time)
        // Three entries per mark (see `Mark.shaderData`); under 4 KB at the cap.
        var markData = drawnMarks.flatMap { $0.shaderData(at: time) }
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
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32,
            indexBuffer: indexBuffer, indexBufferOffset: 0)
        encoder.endEncoding()
    }

    /// The orb's own (object-space) direction that points along `direction`
    /// on screen at `time` (+z towards the viewer). For placing anchors where
    /// a test or a snapshot can see them.
    public static func objectDirection(forView direction: SIMD3<Float>, time: Double) -> SIMD3<Float> {
        let model = uniforms(time: time, aspect: 1, spikeCount: 0, waveSourceCount: 0).model
        let world = SIMD4<Float>(simd_normalize(direction), 0)
        let object = model.transpose * world  // a rotation: its inverse is its transpose
        return simd_normalize(SIMD3<Float>(object.x, object.y, object.z))
    }

    /// The per-frame shape data the vertex shader reads from buffer 2.
    static func shapeData(spikes: [SpikeBase], waveSources: [WaveSource], time: Double) -> [SIMD4<Float>] {
        var data: [SIMD4<Float>] = []
        data.reserveCapacity(spikes.count * 2 + waveSources.count)
        for spike in spikes {
            let state = spike.state(at: time)
            data.append(state.body)
            data.append(state.tip)
        }
        for source in waveSources { data.append(source.state(at: time)) }
        return data.isEmpty ? [.zero] : data
    }

    static func uniforms(
        time: Double, aspect: Float, spikeCount: Int, waveSourceCount: Int, markCount: Int = 0
    ) -> OrbUniforms {
        let spin = Float(time.truncatingRemainder(dividingBy: 2 * .pi / Double(OrbLook.rotationSpeed)))
            * OrbLook.rotationSpeed
        let model = rotationX(OrbLook.axisTilt) * rotationY(spin)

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
                wavePhase(time: time, speed: OrbLook.flankRingSpeed, length: OrbLook.flankRingLength),
            ],
            warble: [OrbLook.warbleAmplitude, OrbLook.warbleSpeed, OrbLook.warbleScale, warbleTime],
            warbleDetail: [
                Float(OrbLook.warbleOctaves), OrbLook.warbleLacunarity, OrbLook.warbleGain,
                OrbLook.warbleOctaveSpeedup,
            ],
            flow: [OrbLook.warbleWarp, OrbLook.flankWarp, Float(waveSourceCount), OrbLook.flankRingReach],
            wave: [
                OrbLook.waveAmplitude, 2 * .pi / OrbLook.waveLength,
                wavePhase(time: time, speed: OrbLook.waveSpeed, length: OrbLook.waveLength), 0,
            ],
            marks: [
                Float(markCount), 2 * .pi / OrbLook.valleyRippleLength, OrbLook.peakWidth, OrbLook.valleyWidth,
            ],
            material: [OrbLook.roughness, OrbLook.specularStrength, OrbLook.ambient, Float(spikeCount)],
            color: SIMD4<Float>(OrbLook.color, 1),
            lightDir: SIMD4<Float>(simd_normalize(OrbLook.lightDirection), 0)
        )
    }

    /// Phase, in 0..<2π, of a wave with crests `length` apart travelling at
    /// `speed`. Worked out in double and wrapped, so the wave never jumps
    /// however long the app runs.
    static func wavePhase(time: Double, speed: Float, length: Float) -> Float {
        let cycles = time * Double(speed) / Double(length)
        return Float((cycles - cycles.rounded(.down)) * 2 * .pi)
    }
}

// MARK: - Spike motion

/// One spike's resting direction, its fixed size and lean, and the fixed
/// random phases that make it swell, sway and wobble on its own rhythm, so the
/// orb moves like liquid rather than pulsing in lockstep.
struct SpikeBase {
    var direction: SIMD3<Float>
    /// Two tangent axes to sway along.
    var tangentA: SIMD3<Float>
    var tangentB: SIMD3<Float>
    var phases: SIMD4<Float>
    var rates: SIMD4<Float>
    /// Phases and rates for width breathing (x) and tip wobble (y, z).
    var tipPhases: SIMD4<Float>
    var tipRates: SIMD4<Float>
    /// Fixed multipliers on the average height and width.
    var heightScale: Float
    var widthScale: Float
    /// Fixed tangent offset of the tip from the body's axis, in radians.
    var lean: SIMD3<Float>

    static func make(count: Int) -> [SpikeBase] {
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
            let tipPhases = signed4() * .pi
            let tipRates = signed4() * 0.4 + 1
            let heightScale = 1 + OrbLook.spikeHeightVariation * rng.nextSigned()
            let widthScale = 1 + OrbLook.spikeWidthVariation * rng.nextSigned()
            let leanAngle = rng.nextSigned() * .pi
            let lean = (a * cos(leanAngle) + b * sin(leanAngle)) * OrbLook.spikeTipLean
            return SpikeBase(
                direction: d, tangentA: a, tangentB: b, phases: phases, rates: rates,
                tipPhases: tipPhases, tipRates: tipRates,
                heightScale: heightScale, widthScale: widthScale, lean: lean)
        }
    }

    /// At `time`: the body's direction (xyz) and height multiplier (w), and the
    /// tip's direction (xyz) and the spike's width multiplier (w).
    func state(at time: Double) -> (body: SIMD4<Float>, tip: SIMD4<Float>) {
        // Wrap time so the sines keep full float precision on long runs.
        let t = Float(time.truncatingRemainder(dividingBy: 10_000)) * OrbLook.spikeMotionSpeed
        let x = rates * t + phases
        let swell = 1 + OrbLook.spikePulse * 0.5 * (sin(x.x) + sin(x.y * 1.7))
        let sway = (tangentA * sin(x.z) + tangentB * sin(x.w * 1.3)) * OrbLook.spikeSway
        let bodyDirection = simd_normalize(direction + sway)

        let y = tipRates * t + tipPhases
        let width = widthScale * (1 + OrbLook.spikeWidthBreath * sin(y.x))
        let wobble = (tangentA * sin(y.y * 1.1) + tangentB * sin(y.z * 0.8)) * OrbLook.spikeTipWobble
        let tipDirection = simd_normalize(bodyDirection + lean + wobble)

        return (SIMD4<Float>(bodyDirection, heightScale * max(swell, 0)), SIMD4<Float>(tipDirection, width))
    }
}

// MARK: - Travelling waves

/// A point the travelling waves spread from. It wanders slowly around its own
/// fixed axis, so the rings never settle into a pattern.
struct WaveSource {
    var direction: SIMD3<Float>
    var axis: SIMD3<Float>
    /// How fast this source wanders, as a multiple of `waveSourceDrift`.
    var rate: Float
    /// Fixed offset added to the wave phase, so sources don't crest together.
    var phase: Float

    static func make(count: Int) -> [WaveSource] {
        var rng = SplitMix64(seed: 0x0_0A_7E5)
        func unit() -> SIMD3<Float> {
            simd_normalize(SIMD3<Float>(rng.nextSigned(), rng.nextSigned(), rng.nextSigned()) + [0, 0, 1e-3])
        }
        return (0..<count).map { _ in
            let direction = unit(), axis = unit()
            // Rates between 0.6x and 1.4x.
            let rate = 1 + 0.4 * rng.nextSigned()
            return WaveSource(direction: direction, axis: axis, rate: rate, phase: rng.nextSigned() * .pi)
        }
    }

    /// Direction (xyz) and phase offset (w) at `time`.
    func state(at time: Double) -> SIMD4<Float> {
        let turns = time * Double(OrbLook.waveSourceDrift * rate) / (2 * .pi)
        let angle = Float((turns - turns.rounded(.down)) * 2 * .pi)
        // Rodrigues' rotation of `direction` around `axis`.
        let k = axis, v = direction
        let rotated = v * cos(angle) + simd_cross(k, v) * sin(angle) + k * simd_dot(k, v) * (1 - cos(angle))
        return SIMD4<Float>(simd_normalize(rotated), phase)
    }
}

// MARK: - Offscreen rendering

extension OrbRenderer {
    /// Renders one frame into a new BGRA8 texture that the CPU can read, with a
    /// fully transparent background. Used by the offscreen-render test.
    public func renderOffscreen(width: Int, height: Int, time: Double) throws -> MTLTexture {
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

        encode(into: commandBuffer, pass: pass, time: time, aspect: Float(width) / Float(height))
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
