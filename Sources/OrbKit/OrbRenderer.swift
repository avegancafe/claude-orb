import Foundation
import Metal
import simd

/// Must match `struct Uniforms` in the shader source.
struct OrbUniforms {
    var model: simd_float4x4
    var projection: simd_float4x4
    var tower: SIMD4<Float>
    var marks: SIMD4<Float>
    var pin: SIMD4<Float>
    var material: SIMD4<Float>
    var color: SIMD4<Float>
    var lightDir: SIMD4<Float>
    var shading: SIMD4<Float>
    var cel: SIMD4<Float>
    var celThresholds: SIMD4<Float>
    var celTones: SIMD4<Float>
    var outline: SIMD4<Float>
    var lines: SIMD4<Float>
    var rim: SIMD4<Float>
    // The stylized models' own block (Jelly, Sea urchin): see the shader.
    var style: SIMD4<Float>
    var styleA: SIMD4<Float>
    var styleB: SIMD4<Float>
    var styleC: SIMD4<Float>
    var styleD: SIMD4<Float>
    var styleE: SIMD4<Float>
    var styleF: SIMD4<Float>
}

/// The shading models the fragment shader knows; must match `shade` there.
enum ShadingModel: Float {
    case smooth = 0
    case cel = 1
    case jelly = 2
    case urchin = 3
}

public enum OrbRendererError: Error {
    case resourceCreationFailed(String)
}

/// Draws the orb with raw Metal. Used both by the on-screen `MTKView` and by
/// the offscreen-render test, so the test exercises the real pipeline,
/// including the runtime shader compile.
public final class OrbRenderer {
    public let device: MTLDevice
    /// Whether this GPU can read the framebuffer in a fragment shader (Apple
    /// GPUs). Without it, Cel's outline also inks shallow folds and there are
    /// no separately controlled interior lines.
    public let readsFramebuffer: Bool
    private let radiusPipeline: MTLComputePipelineState
    private let normalPipeline: MTLComputePipelineState
    private let pipeline: MTLRenderPipelineState
    private let pinPipeline: MTLRenderPipelineState
    private let outlinePipeline: MTLRenderPipelineState
    private let linePipeline: MTLRenderPipelineState?
    private let pinOutlinePipeline: MTLRenderPipelineState
    private let spikePipeline: MTLRenderPipelineState
    private let spikeOutlinePipeline: MTLRenderPipelineState
    private let spikeVertexBuffer: MTLBuffer
    private let spikeIndexBuffer: MTLBuffer
    private let spikeIndexCount: Int
    /// The render mesh's unit points, for placing spike sites.
    private let meshPositions: [SIMD3<Float>]
    private let pinVertexBuffer: MTLBuffer
    private let pinIndexBuffer: MTLBuffer
    private let pinIndexCount: Int
    private let depthState: MTLDepthStencilState
    private let positionBuffer: MTLBuffer
    private let indexBuffer: MTLBuffer
    private let indexCount: Int
    private let vertexCount: Int
    /// The displaced surface, filled once a frame by the `orb_radius` and
    /// `orb_normals` kernels and read by the orb and its ink passes.
    private let surfaceBuffer: MTLBuffer
    /// For each render-mesh point, the triangles round it (offsets into
    /// `faceList`), for its normal.
    private let faceStartBuffer: MTLBuffer
    private let faceListBuffer: MTLBuffer
    /// +1 if the mesh's triangles wind outwards, -1 if inwards.
    private let winding: Float
    /// The fluid: waves and the towers magnets pull up.
    public let fluid: OrbFluid
    /// Each tower's height as last drawn, by session, so pins are hit-tested
    /// where they were drawn.
    public private(set) var towerHeights: [String: Float] = [:]
    /// Each pin's head as last drawn (rest frame), by session, so a pin on a
    /// rattling tower is hit-tested where it was drawn.
    public private(set) var pinHeads: [String: SIMD3<Float>] = [:]
    /// Colour attachment 1: the solids' depth, for the ink passes to read.
    /// Tile memory only, never stored.
    private var solidDepth: MTLTexture?
    static let solidDepthFormat: MTLPixelFormat = .r32Float
    /// The look and motion to draw. Can change between frames.
    public var theme: OrbTheme {
        didSet {
            fluid.motion = theme.motion
            chunks = JellyChunks(style: Self.chunkStyle(theme))
            if theme.bristle != oldValue.bristle { bristle = Bristle(style: theme.bristle, positions: meshPositions) }
        }
    }
    /// Towers and valleys to draw, most recently active first. At most
    /// `OrbLook.maxMarks` are drawn.
    public var marks: [Mark] = []
    /// How strongly the fluid bristles while a session waits.
    public private(set) var anticipation = Anticipation()
    /// The spike sites for this theme.
    public private(set) var bristle: Bristle
    /// How many spikes the last frame drew (0 with nobody waiting).
    public private(set) var spikeCount = 0
    /// Where the user has turned the orb, on top of its automatic spin (view
    /// space; see `OrbSpin`).
    public var rotation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    /// The chunks hanging in Jelly's body (none for other themes).
    public private(set) var chunks = JellyChunks(style: chunkStyle(.default))

    static func chunkStyle(_ theme: OrbTheme) -> JellyChunks.Style {
        guard case .jelly(let jelly) = theme.shading else {
            var none = JellyChunks.Style.standard
            none.count = 0
            return none
        }
        return jelly.chunks
    }

    public convenience init(
        device: MTLDevice,
        colorPixelFormat: MTLPixelFormat,
        depthPixelFormat: MTLPixelFormat = .depth32Float,
        sampleCount: Int = 1,
        theme: OrbTheme = .default
    ) throws {
        try self.init(
            device: device, colorPixelFormat: colorPixelFormat, depthPixelFormat: depthPixelFormat,
            sampleCount: sampleCount, theme: theme, readsFramebuffer: device.supportsFamily(.apple1))
    }

    /// `readsFramebuffer: false` forces the fallback for GPUs without
    /// framebuffer reads, so tests can build it on any Mac.
    init(
        device: MTLDevice, colorPixelFormat: MTLPixelFormat, depthPixelFormat: MTLPixelFormat,
        sampleCount: Int, theme: OrbTheme, readsFramebuffer fetch: Bool
    ) throws {
        self.device = device
        self.theme = theme
        chunks = JellyChunks(style: Self.chunkStyle(theme))
        readsFramebuffer = fetch

        let options = MTLCompileOptions()
        options.preprocessorMacros = ["ORB_FETCH": NSNumber(value: fetch ? 1 : 0)]
        let library = try device.makeLibrary(source: orbShaderSource, options: options)
        guard
            let radiusFunction = library.makeFunction(name: "orb_radius"),
            let normalFunction = library.makeFunction(name: "orb_normals")
        else { throw OrbRendererError.resourceCreationFailed("surface kernels") }
        radiusPipeline = try device.makeComputePipelineState(function: radiusFunction)
        normalPipeline = try device.makeComputePipelineState(function: normalFunction)

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.colorAttachments[0].pixelFormat = colorPixelFormat
        if fetch { descriptor.colorAttachments[1].pixelFormat = Self.solidDepthFormat }
        descriptor.depthAttachmentPixelFormat = depthPixelFormat
        descriptor.rasterSampleCount = sampleCount
        func make(_ label: String, _ vertex: String, _ fragment: String, writesDepthColour: Bool) throws
            -> MTLRenderPipelineState
        {
            descriptor.label = label
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            // Only the solids write the depth attachment; the ink passes read it.
            if fetch { descriptor.colorAttachments[1].writeMask = writesDepthColour ? .all : [] }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        pipeline = try make("Orb", "orb_vertex", "orb_fragment", writesDepthColour: true)
        pinPipeline = try make("Pins", "pin_vertex", "pin_fragment", writesDepthColour: true)
        outlinePipeline = try make("Outline", "orb_outline_vertex", "outline_fragment", writesDepthColour: false)
        linePipeline = fetch
            ? try make("Interior lines", "orb_line_vertex", "line_fragment", writesDepthColour: false) : nil
        pinOutlinePipeline = try make("Pin outlines", "pin_outline_vertex", "ink_fragment", writesDepthColour: false)
        spikePipeline = try make("Spikes", "spike_vertex", "spike_fragment", writesDepthColour: true)
        spikeOutlinePipeline = try make("Spike ink", "spike_outline_vertex", "ink_fragment", writesDepthColour: false)

        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        guard let depthState = device.makeDepthStencilState(descriptor: depthDescriptor) else {
            throw OrbRendererError.resourceCreationFailed("depth state")
        }
        self.depthState = depthState

        let levels = OrbMesh.icosphereLevels(subdivisions: OrbLook.meshSubdivisions)
        let positions = levels.positions
        meshPositions = positions
        bristle = Bristle(style: theme.bristle, positions: positions)
        let indices = levels.indices[OrbLook.meshSubdivisions]
        // packed_float3 on the GPU side: three tightly packed floats per vertex.
        let packed = positions.flatMap { [$0.x, $0.y, $0.z] }
        vertexCount = positions.count
        // Each point's triangles, for its normal.
        var faceCounts = [UInt32](repeating: 0, count: vertexCount + 1)
        for index in indices { faceCounts[Int(index) + 1] += 1 }
        for i in 1...vertexCount { faceCounts[i] += faceCounts[i - 1] }
        var fill = faceCounts
        var faceList = [UInt32](repeating: 0, count: indices.count)
        for (k, index) in indices.enumerated() {
            faceList[Int(fill[Int(index)])] = UInt32(k / 3)
            fill[Int(index)] += 1
        }
        let a = positions[Int(indices[0])], b = positions[Int(indices[1])], c = positions[Int(indices[2])]
        winding = simd_dot(simd_cross(b - a, c - a), a) >= 0 ? 1 : -1
        guard
            let positionBuffer = device.makeBuffer(
                bytes: packed, length: packed.count * MemoryLayout<Float>.stride),
            let indexBuffer = device.makeBuffer(
                bytes: indices, length: indices.count * MemoryLayout<UInt32>.stride),
            let faceStartBuffer = device.makeBuffer(
                bytes: faceCounts, length: faceCounts.count * MemoryLayout<UInt32>.stride),
            let faceListBuffer = device.makeBuffer(
                bytes: faceList, length: faceList.count * MemoryLayout<UInt32>.stride),
            // Two float4s per vertex: position, normal.
            let surfaceBuffer = device.makeBuffer(
                length: vertexCount * 2 * MemoryLayout<SIMD4<Float>>.stride, options: .storageModePrivate)
        else { throw OrbRendererError.resourceCreationFailed("mesh buffers") }
        self.positionBuffer = positionBuffer
        self.indexBuffer = indexBuffer
        self.faceStartBuffer = faceStartBuffer
        self.faceListBuffer = faceListBuffer
        self.surfaceBuffer = surfaceBuffer
        indexCount = indices.count
        fluid = OrbFluid(renderLevels: levels, motion: theme.motion)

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

        let spike = OrbMesh.spike()
        guard
            let spikeVertexBuffer = device.makeBuffer(
                bytes: spike.vertices, length: spike.vertices.count * MemoryLayout<Float>.stride),
            let spikeIndexBuffer = device.makeBuffer(
                bytes: spike.indices, length: spike.indices.count * MemoryLayout<UInt32>.stride)
        else { throw OrbRendererError.resourceCreationFailed("spike buffers") }
        self.spikeVertexBuffer = spikeVertexBuffer
        self.spikeIndexBuffer = spikeIndexBuffer
        spikeIndexCount = spike.indices.count
    }

    /// Encodes one frame of the orb into `pass`. The pass should clear to a
    /// colour with alpha 0 so everything around the orb stays transparent.
    /// - Parameters:
    ///   - time: seconds since the animation started; drives the spin.
    ///   - aspect: drawable width / height.
    ///   - wallTime: now, in seconds since the reference date: the clock the
    ///     fluid runs on, as marks' events are. Leave it out to use `time`
    ///     (offscreen renders, tests).
    ///   - spinTime: the clock the rotation runs on, which the app holds still
    ///     while a peek is open. Leave it out to spin with `time`.
    public func encode(
        into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, time: Double, aspect: Float,
        wallTime: Double? = nil, spinTime: Double? = nil
    ) {
        var drawnMarks = Array(marks.prefix(OrbLook.maxMarks))
        // Step the fluid to now: towers chase their magnets, waves spread.
        fluid.advance(to: wallTime ?? time, marks: drawnMarks)
        // Towers whose marks dropped out are still snapping back: draw them too.
        drawnMarks = Array((drawnMarks + fluid.lingeringMarks).prefix(OrbLook.maxMarks))
        var heights: [String: Float] = [:]
        for mark in drawnMarks { heights[mark.sessionID] = fluid.towerHeight(mark.sessionID) }
        towerHeights = heights
        var uniforms = Self.uniforms(
            time: time, aspect: aspect, markCount: drawnMarks.count, spinTime: spinTime,
            theme: theme, styleTime: wallTime, viewport: Self.viewport(of: pass), rotation: rotation)
        // A body that wobbles on impact (Jelly) squashes before it spins:
        // the pins ride along.
        // A droplet's whole body jitters about the middle (its l = 1 mode):
        // pins and towers ride along.
        let squash = fluid.bodySquash()
        let offset = fluid.bodyOffset()
        uniforms.model = uniforms.model * simd_float4x4(columns: (
            SIMD4(squash.columns.0, 0), SIMD4(squash.columns.1, 0), SIMD4(squash.columns.2, 0), SIMD4(offset, 1)))
        // Anticipation: while a session waits the fluid bristles, on the
        // marks' clock, so it's on twos in Cel.
        anticipation.advance(to: wallTime ?? time, marks: drawnMarks)
        bristle.advance(to: wallTime ?? time, level: anticipation.level)
        let spikes = Bristle.shaderData(bristle.spikes(
            level: anticipation.level, time: wallTime ?? time, marks: drawnMarks,
            towerWidth: OrbLook.towerWidth * theme.towerWidthScale, heights: heights))
        spikeCount = spikes.count / 2
        var jellyData = jellyShaderData(at: wallTime ?? time, model: uniforms.model)
        let towerWidth = OrbLook.towerWidth * theme.towerWidthScale
        var pins = OrbPins.instanceData(drawnMarks, heights: heights, at: wallTime ?? time, towerWidth: towerWidth)
        pinHeads = OrbPins.heads(drawnMarks, heights: heights, at: wallTime ?? time, towerWidth: towerWidth)
        // Two entries per mark (see `Mark.shaderData`); under 4 KB at the cap.
        var markData = drawnMarks.flatMap {
            $0.shaderData(
                height: heights[$0.sessionID] ?? 0, speed: fluid.towerSpeed($0.sessionID),
                sway: $0.currentSway(at: wallTime ?? time, motion: theme.motion),
                inertia: fluid.towerLag(at: $0.anchor), rattle: $0.rattle(at: wallTime ?? time))
        }
        if markData.isEmpty { markData = [.zero] }
        // A fresh buffer each frame: frames in flight still read theirs.
        let waves = fluid.renderHeights()
        guard
            let waveBuffer = device.makeBuffer(
                bytes: waves, length: waves.count * MemoryLayout<Float>.stride, options: .storageModeShared)
        else { return }
        // Far past `setVertexBytes`'s 4 KB: a fresh buffer each frame, too.
        let spikeBuffer = spikes.isEmpty ? nil : device.makeBuffer(
            bytes: spikes, length: spikes.count * MemoryLayout<SIMD4<Float>>.stride, options: .storageModeShared)
        var spikeShape = SIMD4<Float>(theme.bristle.power, theme.bristle.roundness, theme.bristle.inkWidth, 0)

        // Displace the surface once, for the orb and its ink passes: first
        // every point, then (in a second encoder, so the first has finished)
        // the normals from the triangles round each one.
        var count = UInt32(vertexCount)
        let threads = MTLSize(width: vertexCount, height: 1, depth: 1)
        guard let radius = commandBuffer.makeComputeCommandEncoder() else { return }
        radius.label = "Orb surface"
        radius.setComputePipelineState(radiusPipeline)
        radius.setBuffer(positionBuffer, offset: 0, index: 0)
        radius.setBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        radius.setBuffer(waveBuffer, offset: 0, index: 2)
        radius.setBytes(&markData, length: markData.count * MemoryLayout<SIMD4<Float>>.stride, index: 3)
        radius.setBuffer(surfaceBuffer, offset: 0, index: 6)
        radius.setBytes(&count, length: MemoryLayout<UInt32>.stride, index: 7)
        radius.dispatchThreads(threads, threadsPerThreadgroup: Self.group(radiusPipeline))
        radius.endEncoding()
        guard let normals = commandBuffer.makeComputeCommandEncoder() else { return }
        normals.label = "Orb normals"
        var winding = self.winding
        normals.setComputePipelineState(normalPipeline)
        normals.setBuffer(indexBuffer, offset: 0, index: 0)
        normals.setBuffer(faceStartBuffer, offset: 0, index: 1)
        normals.setBuffer(faceListBuffer, offset: 0, index: 2)
        normals.setBytes(&winding, length: MemoryLayout<Float>.stride, index: 3)
        normals.setBuffer(surfaceBuffer, offset: 0, index: 6)
        normals.setBytes(&count, length: MemoryLayout<UInt32>.stride, index: 7)
        normals.dispatchThreads(threads, threadsPerThreadgroup: Self.group(normalPipeline))
        normals.endEncoding()

        if readsFramebuffer, let target = pass.colorAttachments[0].texture {
            pass.colorAttachments[1].texture = solidDepthTexture(matching: target)
            pass.colorAttachments[1].loadAction = .clear
            pass.colorAttachments[1].storeAction = .dontCare
            // Further than any depth, so "nothing solid here" reads as > 1.
            pass.colorAttachments[1].clearColor = MTLClearColor(red: 2, green: 0, blue: 0, alpha: 0)
        }
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Orb"
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.none)
        // A tip that ever pokes past the depth range gets flattened instead
        // of cut open into a hole.
        encoder.setDepthClipMode(.clamp)
        encoder.setVertexBuffer(surfaceBuffer, offset: 0, index: 6)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        var bubbleData = bubbleShaderData(marks: drawnMarks, time: wallTime ?? time, uniforms: uniforms, aspect: aspect)
        uniforms.styleE.z = Float(bubbleData.count)
        if bubbleData.isEmpty { bubbleData = [.zero] }
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        encoder.setFragmentBytes(
            &bubbleData, length: bubbleData.count * MemoryLayout<SIMD4<Float>>.stride, index: 2)
        encoder.setFragmentBytes(
            &jellyData, length: jellyData.count * MemoryLayout<SIMD4<Float>>.stride, index: 3)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32,
            indexBuffer: indexBuffer, indexBufferOffset: 0)

        // Spikes: the fluid's own, standing on the displaced surface.
        if let spikeBuffer {
            encoder.setRenderPipelineState(spikePipeline)
            encoder.setVertexBuffer(spikeVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(spikeBuffer, offset: 0, index: 4)
            encoder.setVertexBytes(&spikeShape, length: MemoryLayout<SIMD4<Float>>.stride, index: 7)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: spikeIndexCount, indexType: .uint32,
                indexBuffer: spikeIndexBuffer, indexBufferOffset: 0, instanceCount: spikeCount)
        }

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

        // Ink, for themes that have it: inverted hulls, the surfaces again
        // pushed out along their normals with the faces towards the viewer
        // culled. Drawn after the solids, so the depth test keeps only the rim
        // sticking out past them: round the silhouette (the outer outline), and
        // where a tower's edge stands in front of the body (interior lines).
        guard theme.hasInk else {
            encoder.endEncoding()
            return
        }
        encoder.setCullMode(Self.outlineCullMode)
        encoder.setRenderPipelineState(outlinePipeline)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32,
            indexBuffer: indexBuffer, indexBufferOffset: 0)
        if let linePipeline, case .cel(let cel) = theme.shading, cel.interiorLineWidth > 0 {
            encoder.setRenderPipelineState(linePipeline)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: indexCount, indexType: .uint32,
                indexBuffer: indexBuffer, indexBufferOffset: 0)
        }
        if let spikeBuffer, theme.bristle.inkWidth > 0 {
            encoder.setRenderPipelineState(spikeOutlinePipeline)
            encoder.setVertexBuffer(spikeVertexBuffer, offset: 0, index: 0)
            encoder.setVertexBuffer(spikeBuffer, offset: 0, index: 4)
            encoder.setVertexBytes(&spikeShape, length: MemoryLayout<SIMD4<Float>>.stride, index: 7)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: spikeIndexCount, indexType: .uint32,
                indexBuffer: spikeIndexBuffer, indexBufferOffset: 0, instanceCount: spikeCount)
        }
        if !pins.isEmpty {
            encoder.setRenderPipelineState(pinOutlinePipeline)
            encoder.setVertexBuffer(pinVertexBuffer, offset: 0, index: 0)
            encoder.drawIndexedPrimitives(
                type: .triangle, indexCount: pinIndexCount, indexType: .uint32,
                indexBuffer: pinIndexBuffer, indexBufferOffset: 0, instanceCount: pins.count)
        }
        encoder.endEncoding()
    }

    /// Jelly's fragment buffer 3 for this frame, its chunks stepped to `time`
    /// under the body's final transform `model`: six header entries (the
    /// transform undone, the chunk count and the look values that don't fit
    /// the uniforms; see the shader), then the chunks. Zeros for other themes.
    func jellyShaderData(at time: Double, model: simd_float4x4) -> [SIMD4<Float>] {
        guard case .jelly(let j) = theme.shading else { return [SIMD4<Float>](repeating: .zero, count: 6) }
        chunks.advance(to: time, model: model, waveHeight: fluid.waveHeight(at:), impacts: fluid.recentImpacts)
        let inverse = model.inverse
        let c = j.chunks
        return [SIMD4(inverse.columns.0.x, inverse.columns.0.y, inverse.columns.0.z, c.wrap),
                SIMD4(inverse.columns.1.x, inverse.columns.1.y, inverse.columns.1.z, c.glint),
                SIMD4(inverse.columns.2.x, inverse.columns.2.y, inverse.columns.2.z, c.glintPower),
                SIMD4(Float(chunks.chunks.count), j.sheenPower, j.causticShimmerScale, 0),
                SIMD4(j.horizon.lowerBound, j.horizon.upperBound, j.causticBand.lowerBound, j.causticBand.upperBound),
                SIMD4(j.causticFade.lowerBound, j.causticFade.upperBound, 0, 0)] + chunks.shaderData()
    }

    /// Sea urchin's bubbles for this frame, as the shader reads them (none
    /// for other themes).
    func bubbleShaderData(marks: [Mark], time: Double, uniforms: OrbUniforms, aspect: Float) -> [SIMD4<Float>] {
        guard case .urchin(let urchin) = theme.shading else { return [] }
        return Bubbles.shaderData(urchin.bubbles.bubbles(
            marks: marks, at: time, model: uniforms.model, projection: uniforms.projection, aspect: aspect))
    }

    /// The size of the pass's target, in pixels.
    static func viewport(of pass: MTLRenderPassDescriptor) -> SIMD2<Float> {
        guard let t = pass.colorAttachments[0].texture else { return [1, 1] }
        return [Float(t.width), Float(t.height)]
    }

    private static func group(_ pipeline: MTLComputePipelineState) -> MTLSize {
        MTLSize(width: min(pipeline.maxTotalThreadsPerThreadgroup, 256), height: 1, depth: 1)
    }

    /// A tile-memory texture for the solids' depth, the size and sample count
    /// of `target`, made again only when those change.
    private func solidDepthTexture(matching target: MTLTexture) -> MTLTexture? {
        if let solidDepth, solidDepth.width == target.width, solidDepth.height == target.height,
           solidDepth.sampleCount == target.sampleCount {
            return solidDepth
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.solidDepthFormat, width: target.width, height: target.height, mipmapped: false)
        descriptor.textureType = target.sampleCount > 1 ? .type2DMultisample : .type2D
        descriptor.sampleCount = target.sampleCount
        descriptor.usage = [.renderTarget]
        descriptor.storageMode = .memoryless
        solidDepth = device.makeTexture(descriptor: descriptor)
        return solidDepth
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

    /// The orb's orientation: object space to view space. The automatic
    /// spin and tilt at `spinTime`, then `rotation` (in view space: where the
    /// user has dragged and flung it, `OrbSpin.rotation`). Everything that
    /// needs to know which way the orb faces (the shader, pins, hit-testing,
    /// where a rock lands) goes through here.
    public static func modelMatrix(
        spinTime: Double, rotationSpeed: Float = OrbLook.rotationSpeed,
        rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> simd_float4x4 {
        let spin = Float(spinTime.truncatingRemainder(dividingBy: 2 * .pi / Double(rotationSpeed)))
            * rotationSpeed
        return simd_float4x4(rotation) * rotationX(OrbLook.axisTilt) * rotationY(spin)
    }

    static func uniforms(
        time: Double, aspect: Float, markCount: Int = 0,
        spinTime: Double? = nil, theme: OrbTheme = .default, styleTime: Double? = nil,
        viewport: SIMD2<Float> = [1, 1], rotation: simd_quatf = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
    ) -> OrbUniforms {
        let model = modelMatrix(spinTime: spinTime ?? time, rotationSpeed: theme.motion.rotationSpeed, rotation: rotation)

        // Orthographic: the farthest tower tip reaches `viewFill` of the view's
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

        // Marks are only evaluated within this reach of their anchor: past
        // three tower widths and three valley widths, both have died away.
        let reach = 3 * max(OrbLook.towerWidth, OrbLook.valleyWidth * 1.5)

        return OrbUniforms(
            model: model,
            projection: projection,
            tower: [OrbLook.towerWidth * theme.towerWidthScale, OrbLook.towerTipNarrowness, OrbLook.towerTipShare, OrbLook.valleyWidth],
            marks: [Float(markCount), cos(min(reach, .pi)), 0, 0],
            pin: SIMD4<Float>(OrbLook.pinColor, 0),
            material: [0, 0, theme.ambient, 0],
            color: SIMD4<Float>(theme.color, 1),
            lightDir: SIMD4<Float>(simd_normalize(OrbLook.lightDirection), 0),
            shading: [0, 0, 0, 0], cel: .zero, celThresholds: .zero, celTones: .zero,
            // Depth runs 0...1 across 2 × maxRadius object units.
            outline: [0, 0, 0, 2 * r], lines: .zero, rim: .zero,
            // The stylized models' shimmer (Jelly's caustic and drifting chunks, Sea urchin's
            // caustics) runs on the wall clock, kept small for float precision.
            style: [Float((styleTime ?? time).truncatingRemainder(dividingBy: 3600)), viewport.y, viewport.x, 0],
            styleA: .zero, styleB: .zero, styleC: .zero, styleD: .zero, styleE: .zero, styleF: .zero
        ).with(shading: theme.shading)
    }

    /// Up to four values, the rest filled with `filler`.
    static func padded(_ values: [Float], with filler: Float) -> SIMD4<Float> {
        var out = SIMD4<Float>(repeating: filler)
        for (i, v) in values.prefix(4).enumerated() { out[i] = v }
        return out
    }

}

extension OrbUniforms {
    /// These uniforms with a theme's shading model and its parameters filled in.
    func with(shading: OrbTheme.Shading) -> OrbUniforms {
        var u = self
        switch shading {
        case .smooth(let smooth):
            u.shading = [ShadingModel.smooth.rawValue, smooth.roughness, smooth.specularStrength, smooth.rimPower]
            u.rim = SIMD4<Float>(smooth.rimColor, smooth.rimStrength)
        case .cel(let cel):
            u.shading = [ShadingModel.cel.rawValue, 0, 0, 0]
            u.cel = [Float(cel.bandCount), cel.specularCutoff, cel.specularTone, cel.outlineTone]
            u.celThresholds = OrbRenderer.padded(cel.bandThresholds, with: 2)
            u.celTones = OrbRenderer.padded(cel.bandTones, with: 1)
            u.outline = [cel.outlineWidth, cel.pinOutlineWidth, cel.interiorLineWidth, u.outline.w]
            u.lines = [cel.interiorLineThreshold, cel.interiorLineFade, cel.edgeSoftness, 0]
        case .jelly(let j):
            u.shading = [ShadingModel.jelly.rawValue, 0, 0, 0]
            u.styleA = [j.absorption, j.seeThrough, j.backdropLevel, j.scatter]
            u.styleB = [j.fresnelBase, j.groundLevel, j.skyLevel, j.wrap]
            u.styleC = [j.specularStrength, j.shininess, j.refractiveIndex, j.sheen]
            u.styleD = [j.towerPath, j.towerPathRamp, j.chunks.density, j.chunks.light]
            u.styleE = [j.causticStrength, j.causticPower, j.causticLift, j.chunks.rounding]
            u.styleF = [j.causticShimmer, j.causticRate, j.chunks.cloudiness, j.refractedPathShare]
        case .urchin(let r):
            u.shading = [ShadingModel.urchin.rawValue, 0, 0, 0]
            u.styleA = [r.paperLift, r.dotCell, 0, r.grain]
            u.styleB = [r.causticStrength, r.causticScale, r.causticSpeed, r.causticSharpness]
            u.styleC = [r.wrap, r.fog, r.depthDarkening, r.specularStrength]
            u.styleD = SIMD4(r.misregistration.x, r.misregistration.y, r.inkGamma, r.keyLine)
            u.styleE = [r.minDotPixels, r.lightLevel, 0, r.bubbleRing]
            u.styleF = [r.paperGrain, 0, 0, 0]
        }
        return u
    }
}

// MARK: - Per-frame mark data

extension Mark {
    /// The two entries the shader reads for this mark, with its tower at
    /// `height` and moving at `speed` (from the fluid):
    /// - anchor (xyz) and tower height (w);
    /// - tower tip direction (xyz): leaning with the bounce, in a direction
    ///   fixed per session; and valley mound height (w).
    /// `inertia` is how far a turn of the whole orb leaves the tip lagging
    /// behind (object space, across the anchor; `OrbFluid.towerLag`).
    /// `rattle` is a waiting tower's sideways shake (`Mark.rattle`).
    func shaderData(
        height: Float, speed: Float, sway: Float = 0, inertia: SIMD3<Float> = .zero, rattle: SIMD3<Float> = .zero
    ) -> [SIMD4<Float>] {
        let helper: SIMD3<Float> = abs(anchor.y) < 0.99 ? [0, 1, 0] : [1, 0, 0]
        let a = simd_normalize(simd_cross(anchor, helper))
        let b = simd_cross(anchor, a)
        let side = a * cos(phase) + b * sin(phase)
        let lean = max(-0.08, min(0.08, OrbLook.towerTipLean * speed + sway))
        var lag = inertia - simd_dot(inertia, anchor) * anchor
        let lagLength = simd_length(lag)
        if lagLength > OrbLook.towerLagMax { lag *= OrbLook.towerLagMax / lagLength }
        let tip = simd_normalize(anchor + side * lean + lag + rattle)
        return [SIMD4<Float>(anchor, height), SIMD4<Float>(tip, valley)]
    }
}

extension Mark {
    /// How far the theme's current leans this tower's tip at `time`, in
    /// radians: a slow sway, out of step with every other tower's.
    func currentSway(at time: Double, motion: OrbTheme.Motion) -> Float {
        guard motion.currentSway > 0 else { return 0 }
        let cycles = (time * Double(motion.currentRate) + Double(phase) / (2 * .pi))
            .truncatingRemainder(dividingBy: 1)
        return motion.currentSway * Float(sin(cycles * 2 * .pi))
    }
}

// MARK: - Offscreen rendering

extension OrbRenderer {
    /// Renders one frame into a new BGRA8 texture that the CPU can read, with a
    /// fully transparent background. Used by the offscreen-render test.
    /// - Parameter sampleCount: multisampling, as the app uses (4); must match
    ///   the renderer's. The result is the resolved, single-sample image.
    public func renderOffscreen(
        width: Int, height: Int, time: Double, wallTime: Double? = nil, spinTime: Double? = nil,
        sampleCount: Int = 1
    ) throws -> MTLTexture {
        let colorDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        colorDescriptor.usage = [.renderTarget]
        colorDescriptor.storageMode = .managed
        let depthDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthDescriptor.usage = [.renderTarget]
        depthDescriptor.storageMode = .private
        let multisample = sampleCount > 1
        if multisample {
            depthDescriptor.textureType = .type2DMultisample
            depthDescriptor.sampleCount = sampleCount
        }
        let samplesDescriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        samplesDescriptor.textureType = .type2DMultisample
        samplesDescriptor.sampleCount = max(sampleCount, 1)
        samplesDescriptor.usage = [.renderTarget]
        samplesDescriptor.storageMode = .private

        guard
            let color = device.makeTexture(descriptor: colorDescriptor),
            let depth = device.makeTexture(descriptor: depthDescriptor),
            let samples = multisample ? device.makeTexture(descriptor: samplesDescriptor) : color,
            let queue = device.makeCommandQueue(),
            let commandBuffer = queue.makeCommandBuffer()
        else { throw OrbRendererError.resourceCreationFailed("offscreen targets") }

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = samples
        pass.colorAttachments[0].loadAction = .clear
        if multisample {
            pass.colorAttachments[0].resolveTexture = color
            pass.colorAttachments[0].storeAction = .multisampleResolve
        } else {
            pass.colorAttachments[0].storeAction = .store
        }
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
