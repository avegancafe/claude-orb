// Renders one frame of the orb offscreen and writes it as a PNG with a
// transparent background, so look changes can be compared side by side.
//
//     swift run OrbSnapshot docs/look/after-t0.png 0 720
//
// Arguments: output path, time in seconds (default 0), side in pixels (default 720).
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
