// Renders one frame of the orb offscreen and writes it as a PNG with a
// transparent background, so look changes can be compared side by side.
//
//     swift run -c release OrbSnapshot docs/look/after-t0.png 0 720 [frames]
//
// Arguments: output path, time in seconds (default 0), side in pixels (default
// 720). With a frame count, it also times that many frames and prints the
// average, to check a look change against the all-day budget.
import CoreGraphics
import Foundation
import ImageIO
import Metal
import OrbKit
import UniformTypeIdentifiers

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: OrbSnapshot <out.png> [time] [size]\n".data(using: .utf8)!)
    exit(2)
}
let outPath = args[1]
let time = args.count > 2 ? Double(args[2]) ?? 0 : 0
let side = args.count > 3 ? Int(args[3]) ?? 720 : 720

guard let device = MTLCreateSystemDefaultDevice() else {
    FileHandle.standardError.write("no Metal device\n".data(using: .utf8)!)
    exit(1)
}
let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm)
let texture = try renderer.renderOffscreen(width: side, height: side, time: time)

var bytes = [UInt8](repeating: 0, count: side * side * 4)
texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)

// The renderer writes premultiplied BGRA, top row first.
let bitmapInfo = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue
guard
    let context = CGContext(
        data: &bytes, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo),
    let image = context.makeImage(),
    let destination = CGImageDestinationCreateWithURL(
        URL(fileURLWithPath: outPath) as CFURL, UTType.png.identifier as CFString, 1, nil)
else {
    FileHandle.standardError.write("could not encode PNG\n".data(using: .utf8)!)
    exit(1)
}
CGImageDestinationAddImage(destination, image, nil)
guard CGImageDestinationFinalize(destination) else {
    FileHandle.standardError.write("could not write \(outPath)\n".data(using: .utf8)!)
    exit(1)
}
print("wrote \(outPath) (\(side)x\(side), t=\(time)s)")

if args.count > 4, let frames = Int(args[4]), frames > 0 {
    let color = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: side, height: side, mipmapped: false)
    color.usage = [.renderTarget]
    color.storageMode = .private
    let depth = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .depth32Float, width: side, height: side, mipmapped: false)
    depth.usage = [.renderTarget]
    depth.storageMode = .private
    guard let colorTexture = device.makeTexture(descriptor: color),
          let depthTexture = device.makeTexture(descriptor: depth),
          let queue = device.makeCommandQueue()
    else { exit(1) }
    let pass = MTLRenderPassDescriptor()
    pass.colorAttachments[0].texture = colorTexture
    pass.colorAttachments[0].loadAction = .clear
    pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
    pass.depthAttachment.texture = depthTexture
    pass.depthAttachment.loadAction = .clear
    pass.depthAttachment.storeAction = .dontCare
    // Submit every frame back to back and wait once, so the GPU stays busy
    // (and clocked up) and the average is the real cost of a frame.
    let start = Date()
    var last: MTLCommandBuffer?
    for frame in 0..<frames {
        guard let commandBuffer = queue.makeCommandBuffer() else { exit(1) }
        renderer.encode(into: commandBuffer, pass: pass, time: time + Double(frame) / 30, aspect: 1)
        commandBuffer.commit()
        last = commandBuffer
    }
    last?.waitUntilCompleted()
    let seconds = Date().timeIntervalSince(start)
    print(String(format: "%.3f ms per frame over %d frames, back to back", seconds / Double(frames) * 1000, frames))
}
