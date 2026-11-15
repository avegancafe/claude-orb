// Renders one frame of the orb offscreen and writes it as a PNG with a
// transparent background, so look changes can be compared side by side.
//
//     swift run -c release OrbSnapshot docs/look/after-t0.png 0 720 [frames]
//     swift run OrbSnapshot docs/look/marks.png 2 720 --demo-marks
//
// Arguments: output path, time in seconds (default 0), side in pixels (default
// 720). With a frame count, it also times that many frames and prints the
// average, to check a look change against the all-day budget. With
// `--demo-marks`, four made-up sessions mark the side facing the viewer:
// waiting (with its red pin), working, done, and done four days ago
// (eroded). With `--demo-hover`, a hover ripple spreads from the middle.
// `--theme cel` picks a theme (default ferrofluid); a stepped theme's time is
// held to the start of its step, as the app does.
import CoreGraphics
import Foundation
import ImageIO
import Metal
import OrbKit
import UniformTypeIdentifiers

let demoMarks = CommandLine.arguments.contains("--demo-marks")
let demoHover = CommandLine.arguments.contains("--demo-hover")
var themeID = OrbTheme.default.id
var rest = Array(CommandLine.arguments)
if let i = rest.firstIndex(of: "--theme"), i + 1 < rest.count {
    themeID = rest[i + 1]
    rest.removeSubrange(i...(i + 1))
}
guard let theme = OrbTheme.named(themeID) else {
    let names = OrbTheme.all.map(\.id).joined(separator: ", ")
    FileHandle.standardError.write("unknown theme \(themeID); one of \(names)\n".data(using: .utf8)!)
    exit(2)
}
let args = rest.filter { !$0.hasPrefix("--demo-") }
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: OrbSnapshot <out.png> [time] [size]\n".data(using: .utf8)!)
    exit(2)
}
let outPath = args[1]
var clock = OrbClock(stepRate: theme.stepRate)
clock.tick(elapsed: args.count > 2 ? Double(args[2]) ?? 0 : 0, wall: { 0 }, spinPaused: false)
let time = clock.time
let side = args.count > 3 ? Int(args[3]) ?? 720 : 720

guard let device = MTLCreateSystemDefaultDevice() else {
    FileHandle.standardError.write("no Metal device\n".data(using: .utf8)!)
    exit(1)
}
let renderer = try OrbRenderer(device: device, colorPixelFormat: .bgra8Unorm, theme: theme)
if demoMarks { renderer.marks = demoSessionMarks(at: time) }
if demoHover {
    let middle = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time)
    renderer.hoverRings = [HoverRing(origin: middle, startTime: time - 0.35)]
}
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
print("wrote \(outPath) (\(side)x\(side), t=\(time)s, \(theme.name))")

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

/// Four made-up sessions on the side facing the viewer at `time`.
func demoSessionMarks(at time: Double) -> [Mark] {
    let now = Date()
    func session(
        _ id: String, view: SIMD3<Float>, state: LiveState, questions: Int, workMinutes: Double, idleDays: Double
    ) -> OrbSession {
        let d = OrbRenderer.objectDirection(forView: view, time: time)
        var s = OrbSession(
            id: id, anchor: SIMD3<Double>(Double(d.x), Double(d.y), Double(d.z)),
            at: now.addingTimeInterval(-idleDays * 86_400 - 3600), parentPID: 0, cwd: nil)
        s.lastEventAt = now.addingTimeInterval(-idleDays * 86_400)
        s.liveState = state
        s.questionCount = questions
        s.workSeconds = workMinutes * 60
        return s
    }
    let sessions = [
        session("demo-waiting", view: [-0.86, 0.30, 0.42], state: .waiting, questions: 4, workMinutes: 5, idleDays: 0),
        session("demo-working", view: [0.40, 0.30, 0.87], state: .working, questions: 1, workMinutes: 90, idleDays: 0),
        session("demo-done", view: [-0.30, -0.86, 0.42], state: .done, questions: 6, workMinutes: 30, idleDays: 0),
        session("demo-eroded", view: [0.78, -0.48, 0.40], state: .done, questions: 6, workMinutes: 30, idleDays: 4),
    ]
    return OrbMarks.marks(from: sessions, now: now)
}
