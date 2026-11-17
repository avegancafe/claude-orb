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
// (eroded). `--demo-anticipation` plays the 1.5 s before the frame first, so
// the fluid's bristling for the waiting session is in full swing;
// `--demo-calm` makes that session working instead, so nobody waits and
// nothing bristles.
// `--theme cel` picks a theme (default ferrofluid); a stepped theme's time is
// held to the start of its step, as the app does.
//
// The fluid starts at rest, so a single moment shows no waves. A scenario
// plays a few seconds of events through it first and renders the end:
// `--scenario towers` raises three working and waiting towers on the side
// facing the viewer, with work coming in and a question; `--scenario
// snapback` ends a long session 0.35 s before the frame, mid snap-back;
// `--scenario rain` renders 0.35 s after the latest raindrop to land on the
// side facing the viewer (so the frame's time moves to then); `--scenario
// click` presses the middle of the ball firmly 0.6 s before the frame (its
// crater has thrown up its jet, and the first ring is out); `--scenario
// rings` presses early enough that the whole ring train is out (0.4 s after
// the last pulse).
//
// `--spin 20` turns the orb 20° further than its time would, with everything
// else (the fluid, the shimmer) held at that time: two renders a few degrees
// apart show what turns with the orb and what stays with the light.
//
// `--background checker` lays the frame over a grey-and-white checkerboard
// (premultiplied "over", as the window server does) and writes it opaque, to
// show what a see-through theme (Jelly) lets through.
import CoreGraphics
import Foundation
import ImageIO
import Metal
import OrbKit
import simd
import UniformTypeIdentifiers

let demoMarks = CommandLine.arguments.contains("--demo-marks")
let warmAnticipation = CommandLine.arguments.contains("--demo-anticipation")
let calm = CommandLine.arguments.contains("--demo-calm")
var themeID = OrbTheme.default.id
var rest = Array(CommandLine.arguments)
if let i = rest.firstIndex(of: "--theme"), i + 1 < rest.count {
    themeID = rest[i + 1]
    rest.removeSubrange(i...(i + 1))
}
var scenario: String?
if let i = rest.firstIndex(of: "--scenario"), i + 1 < rest.count {
    scenario = rest[i + 1]
    rest.removeSubrange(i...(i + 1))
}
var background: String?
if let i = rest.firstIndex(of: "--background"), i + 1 < rest.count {
    background = rest[i + 1]
    rest.removeSubrange(i...(i + 1))
}
var extraSpin: Float = 0
if let i = rest.firstIndex(of: "--spin"), i + 1 < rest.count {
    extraSpin = Float(rest[i + 1]) ?? 0
    rest.removeSubrange(i...(i + 1))
}
// Which model moves the surface. Waves by default, so stills taken before
// the droplet existed still compare like for like.
var fluidModel = FluidModel.waves
if let i = rest.firstIndex(of: "--fluid"), i + 1 < rest.count {
    guard let model = FluidModel(rawValue: rest[i + 1]) else {
        FileHandle.standardError.write("unknown fluid \(rest[i + 1]); waves or droplet\n".data(using: .utf8)!)
        exit(2)
    }
    fluidModel = model
    rest.removeSubrange(i...(i + 1))
}
// The droplet's idle jitter (`OrbLook.dropletIdleJitter`, 0 by default).
var idleJitter: Float?
if let i = rest.firstIndex(of: "--jitter"), i + 1 < rest.count {
    idleJitter = Float(rest[i + 1])
    rest.removeSubrange(i...(i + 1))
}
// A clip: this many more frames after the still, 1/24 s apart, written
// beside it as <out>-001.png and on, the fluid playing on between them.
var clipFrames = 0
if let i = rest.firstIndex(of: "--clip"), i + 1 < rest.count {
    clipFrames = Int(rest[i + 1]) ?? 0
    rest.removeSubrange(i...(i + 1))
}
// How long after the rock or raindrop lands to render (the click and rain
// scenarios), in seconds.
var after: Double?
if let i = rest.firstIndex(of: "--after"), i + 1 < rest.count {
    after = Double(rest[i + 1])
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
renderer.fluid.model = fluidModel
if let idleJitter { renderer.fluid.idleJitter = idleJitter }
if demoMarks {
    // The demo's wait started half a minute before the frame, on the clock
    // offscreen renders run on, so its tower is mid-rattle.
    renderer.marks = demoSessionMarks(at: time).map {
        var m = $0
        if m.liveState == .waiting { m.waitingSince = time - 30 }
        return m
    }
}
var frameTime = time
switch scenario {
case nil: break
case "towers": playTowers(renderer, until: time)
case "snapback": playSnapBack(renderer, until: time)
case "rain": frameTime = playRain(renderer, before: time)
case "click": playClick(renderer, until: time, rings: false)
case "rings": playClick(renderer, until: time, rings: true)
default:
    FileHandle.standardError.write("unknown scenario \(scenario!); towers, snapback, rain, click or rings\n".data(using: .utf8)!)
    exit(2)
}
let spinTime = frameTime + Double(extraSpin * .pi / 180 / theme.motion.rotationSpeed)
if warmAnticipation {
    // Anticipation pops up within a third of a second: play the 1.5 s
    // before the frame (small and quick) so the bristling is in full swing.
    for k in stride(from: 90, to: 0, by: -2) {
        let ago = Double(k) / 60
        _ = try renderer.renderOffscreen(width: 64, height: 64, time: frameTime - ago, spinTime: spinTime - ago)
    }
}
let texture = try renderer.renderOffscreen(width: side, height: side, time: frameTime, spinTime: spinTime)

var bytes = [UInt8](repeating: 0, count: side * side * 4)
texture.getBytes(&bytes, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)

if let background {
    guard background == "checker" else {
        FileHandle.standardError.write("unknown background \(background); checker\n".data(using: .utf8)!)
        exit(2)
    }
    // Squares a 24th of the side, white and grey.
    let square = max(side / 24, 1)
    for y in 0..<side {
        for x in 0..<side {
            let bg: Float = ((x / square) + (y / square)) % 2 == 0 ? 1 : 0.55
            let i = (y * side + x) * 4
            let keep = 1 - Float(bytes[i + 3]) / 255
            for c in 0..<3 { bytes[i + c] = UInt8(min(Float(bytes[i + c]) + keep * bg * 255, 255).rounded()) }
            bytes[i + 3] = 255
        }
    }
}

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
print("wrote \(outPath) (\(side)x\(side), t=\(time)s, \(theme.name)\(extraSpin != 0 ? ", spun \(extraSpin)°" : ""))")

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

for k in stride(from: 1, through: clipFrames, by: 1) {
    let later = Double(k) / 24
    let frame = try renderer.renderOffscreen(width: side, height: side, time: frameTime + later, spinTime: spinTime + later)
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    frame.getBytes(&pixels, bytesPerRow: side * 4, from: MTLRegionMake2D(0, 0, side, side), mipmapLevel: 0)
    let path = (outPath as NSString).deletingPathExtension + String(format: "-%03d.png", k)
    guard
        let context = CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: bitmapInfo),
        let image = context.makeImage(),
        let destination = CGImageDestinationCreateWithURL(
            URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)
    else { exit(1) }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { exit(1) }
}
if clipFrames > 0 { print("wrote \(clipFrames) more frames, 1/24 s apart") }

/// Four made-up sessions on the side facing the viewer at `time`.
func demoSessionMarks(at time: Double) -> [Mark] {
    let now = Date()
    func session(
        _ id: String, view: SIMD3<Float>, state: LiveState, questions: Int, workMinutes: Double, idleDays: Double
    ) -> OrbSession {
        let d = OrbRenderer.objectDirection(forView: view, time: time, rotationSpeed: theme.motion.rotationSpeed)
        var s = OrbSession(
            id: id, anchor: SIMD3<Double>(Double(d.x), Double(d.y), Double(d.z)),
            at: now.addingTimeInterval(-idleDays * 86_400 - 3600), parentPID: 0, cwd: nil)
        s.lastEventAt = now.addingTimeInterval(-idleDays * 86_400)
        s.liveState = state
        s.questionCount = questions
        s.workSeconds = workMinutes * 60
        if state == .done { s.endedAt = s.lastEventAt }
        return s
    }
    let sessions = [
        session("demo-waiting", view: [-0.86, 0.30, 0.42], state: calm ? .working : .waiting, questions: 4, workMinutes: 5, idleDays: 0),
        session("demo-working", view: [0.40, 0.30, 0.87], state: .working, questions: 1, workMinutes: 90, idleDays: 0),
        session("demo-done", view: [-0.30, -0.86, 0.42], state: .done, questions: 6, workMinutes: 30, idleDays: 0),
        session("demo-eroded", view: [0.78, -0.48, 0.40], state: .done, questions: 6, workMinutes: 30, idleDays: 4),
    ]
    return OrbMarks.marks(from: sessions, now: now)
}

// MARK: - Scenarios

/// A session's mark facing the viewer along `view` at `time`, after `minutes` of work.
func scenarioMark(
    _ id: String, view: SIMD3<Float>, at time: Double, state: LiveState, ended: Bool = false, minutes: Double,
    questions: [Double] = [], work: [Double] = []
) -> Mark {
    Mark(
        anchor: OrbRenderer.objectDirection(forView: view, time: time, rotationSpeed: theme.motion.rotationSpeed),
        pull: OrbMarks.pull(workSeconds: minutes * 60), valley: OrbMarks.valley(workSeconds: minutes * 60),
        liveState: state, ended: ended, phase: Float(id.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 97) / 97 * 2 * .pi,
        questionTimes: questions, workTimes: work, sessionID: id)
}

/// Steps the fluid through `marks(t)` from `start` to `end`, as the app would.
/// A see-through theme draws a small frame each step instead, so its chunks
/// are stepped (and sway) too.
func play(_ renderer: OrbRenderer, from start: Double, to end: Double, marks: (Double) -> [Mark]) {
    var t = start
    while t < end - 1e-9 {
        t = min(t + 1.0 / 30, end)
        renderer.marks = marks(t)
        if renderer.theme.isTranslucent {
            _ = try? renderer.renderOffscreen(width: 32, height: 32, time: t)
        } else {
            renderer.fluid.advance(to: t, marks: renderer.marks)
        }
    }
}

/// Four magnets appear 2.4 s before `time`: two working (work arriving
/// every 1.2 s), one waiting (yanked by its question 1.1 s in), and one done
/// with its turn, standing quietly; plus an ended session's valley.
func playTowers(_ renderer: OrbRenderer, until time: Double) {
    let start = time - 2.4
    renderer.fluid.advance(to: start, marks: [])
    play(renderer, from: start, to: time) { t in
        let work = stride(from: start + 0.3, through: t, by: 1.2).map { $0 }
        return [
            scenarioMark("towers-a", view: [0.45, 0.35, 0.82], at: time, state: .working, minutes: 45, work: work),
            scenarioMark("towers-b", view: [-0.55, -0.15, 0.82], at: time, state: .working, minutes: 8, work: work),
            scenarioMark(
                "towers-c", view: [-0.15, 0.62, 0.77], at: time, state: .waiting, minutes: 20,
                questions: [start + 1.1]),
            scenarioMark("towers-d", view: [0.3, -0.7, 0.65], at: time, state: .done, ended: true, minutes: 90),
            scenarioMark("towers-e", view: [0.8, 0.1, 0.55], at: time, state: .done, minutes: 15),
        ]
    }
}

/// A session that has worked for an hour ends 0.35 s before `time`.
func playSnapBack(_ renderer: OrbRenderer, until time: Double) {
    let end = time - 0.35
    let view: SIMD3<Float> = [0.35, 0.25, 0.9]
    renderer.fluid.advance(to: end - 2, marks: [scenarioMark("snap", view: view, at: time, state: .working, minutes: 60)])
    play(renderer, from: end - 2, to: time) { t in
        [scenarioMark("snap", view: view, at: time, state: t < end ? .working : .done, ended: t >= end, minutes: 60)]
    }
}

/// No sessions; renders 0.35 s after the latest raindrop before `time` that
/// lands on the side facing the viewer. Returns that moment.
func playRain(_ renderer: OrbRenderer, before time: Double) -> Double {
    let motion = renderer.theme.motion
    let drops = Raindrops(interval: motion.raindropInterval).drops(after: time - 120, through: time)
    let facing = drops.last { drop in
        let view = OrbRenderer.objectDirection(forView: [0, 0, 1], time: drop.time + (after ?? 0.35), rotationSpeed: motion.rotationSpeed)
        return simd_dot(view, drop.direction) > 0.75
    }
    let landed = facing?.time ?? time
    renderer.fluid.advance(to: landed - 3, marks: [])
    play(renderer, from: landed - 3, to: landed + (after ?? 0.35)) { _ in [] }
    return landed + (after ?? 0.35)
}

/// No sessions; a firm trackpad press in the middle of the ball 0.2 s before `time`.
func playClick(_ renderer: OrbRenderer, until time: Double, rings: Bool) {
    let motion = renderer.theme.motion
    // Just after the jet, or long enough for the last ring to be out.
    let lead = after ?? (rings ? 2 * motion.clickPulseGap + 0.4 : 0.6)
    let middle = OrbRenderer.objectDirection(forView: [0, 0, 1], time: time - lead, rotationSpeed: motion.rotationSpeed)
    // Any demo marks stay (with `--demo-marks`), to show a click among them.
    let marks = renderer.marks
    renderer.fluid.advance(to: time - lead, marks: marks)
    renderer.fluid.poke(ClickRipple.Impulse(direction: middle, share: ClickRipple.share(pressure: 0.8, stage: 1)))
    play(renderer, from: time - lead, to: time) { _ in marks }
}
