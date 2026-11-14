import Metal
import simd

/// Must match `struct Uniforms` in the shader source.
struct OrbUniforms {
    var model: simd_float4x4
    var projection: simd_float4x4
    var spike: SIMD4<Float>
    var warble: SIMD4<Float>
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
    private let spikeBuffer: MTLBuffer
    private let spikeCount: Int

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

        let spikes = OrbMesh.spikeDirections(count: OrbLook.spikeCount).map { SIMD4<Float>($0, 0) }
        spikeCount = spikes.count
        // Metal rejects zero-length buffers, so always allocate at least one.
        let spikeBytes = max(spikes.count, 1) * MemoryLayout<SIMD4<Float>>.stride
        guard let spikeBuffer = device.makeBuffer(length: spikeBytes) else {
            throw OrbRendererError.resourceCreationFailed("spike buffer")
        }
        spikes.withUnsafeBytes { spikeBuffer.contents().copyMemory(from: $0.baseAddress!, byteCount: $0.count) }
        self.spikeBuffer = spikeBuffer
    }

    /// Encodes one frame of the orb into `pass`. The pass should clear to a
    /// colour with alpha 0 so everything around the orb stays transparent.
    /// - Parameters:
    ///   - time: seconds since the animation started; drives spin and warble.
    ///   - aspect: drawable width / height.
    public func encode(into commandBuffer: MTLCommandBuffer, pass: MTLRenderPassDescriptor, time: Double, aspect: Float) {
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "Orb"
        var uniforms = Self.uniforms(time: time, aspect: aspect, spikeCount: spikeCount)
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.none)
        encoder.setVertexBuffer(positionBuffer, offset: 0, index: 0)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        encoder.setVertexBuffer(spikeBuffer, offset: 0, index: 2)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<OrbUniforms>.stride, index: 1)
        encoder.drawIndexedPrimitives(
            type: .triangle, indexCount: indexCount, indexType: .uint32,
            indexBuffer: indexBuffer, indexBufferOffset: 0)
        encoder.endEncoding()
    }

    static func uniforms(time: Double, aspect: Float, spikeCount: Int) -> OrbUniforms {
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

        return OrbUniforms(
            model: model,
            projection: projection,
            spike: [OrbLook.spikeHeight, OrbLook.spikeWidth, OrbLook.spikeSharpness, Float(spikeCount)],
            warble: [OrbLook.warbleAmplitude, OrbLook.warbleSpeed, OrbLook.warbleScale, warbleTime],
            material: [OrbLook.roughness, OrbLook.specularStrength, OrbLook.ambient, 0],
            color: SIMD4<Float>(OrbLook.color, 1),
            lightDir: SIMD4<Float>(simd_normalize(OrbLook.lightDirection), 0)
        )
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
