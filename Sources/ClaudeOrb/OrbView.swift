import AppKit
import MetalKit
import OrbKit

/// Draws the orb with Metal, lets clicks outside the ball fall through to
/// whatever is behind, and moves the window when the ball is dragged.
final class OrbView: MTKView, MTKViewDelegate {
    /// Called when a drag ends, so the new position can be saved.
    var onMoved: (() -> Void)?
    /// The marks to draw at a moment. Polled about once a second: erosion is
    /// slow, and a live-state change showing up within a second is plenty.
    var markSource: ((Date) -> [Mark])?
    private var lastMarkRefresh: CFTimeInterval = -.infinity
    private static let markRefreshInterval: CFTimeInterval = 1

    /// True while the peek is open. The orb's rotation holds while it's set
    /// (so the pin stays under the peek's arrow); the warble and ripples carry on.
    var pausesRotation = false
    /// Called when a click (no drag) lands on a pin, with the pin's session
    /// and a small rect round its head in this view's coordinates.
    var onPinClicked: ((String, NSRect) -> Void)?

    /// The clock the spin runs on: it stands still while `pausesRotation` is set.
    private var spinTime: Double = 0
    private var lastFrameTime: CFTimeInterval?
    /// Rings spreading from under the pointer, and when the last one started.
    private var hoverRings: [HoverRing] = []
    private var lastHoverRingTime = -Double.infinity

    private let renderer: OrbRenderer
    private let commandQueue: MTLCommandQueue
    private let startTime = CACurrentMediaTime()

    // Drag tracking, in screen coordinates. The window moves under the cursor,
    // so window coordinates would make the drag jitter.
    private var mouseDownLocation: NSPoint?
    private var mouseDownOrigin: NSPoint = .zero
    private var isDragging = false
    /// Moves shorter than this stay a click.
    private let dragThreshold: CGFloat = 3

    init?(orbFrame frame: NSRect) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            return nil
        }
        let sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        do {
            renderer = try OrbRenderer(
                device: device, colorPixelFormat: .bgra8Unorm,
                depthPixelFormat: .depth32Float, sampleCount: sampleCount)
        } catch {
            FileHandle.standardError.write(Data("ClaudeOrb: couldn't build the orb renderer: \(error)\n".utf8))
            return nil
        }
        commandQueue = queue
        super.init(frame: frame, device: device)

        colorPixelFormat = .bgra8Unorm
        depthStencilPixelFormat = .depth32Float
        self.sampleCount = sampleCount
        clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        preferredFramesPerSecond = OrbLook.framesPerSecond
        wantsLayer = true
        layer?.isOpaque = false
        layer?.backgroundColor = .clear
        delegate = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        // Make sure the CAMetalLayer keeps its alpha channel.
        layer?.isOpaque = false
    }

    // MARK: Drawing

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        updateClickThrough()
        guard
            let pass = currentRenderPassDescriptor,
            let drawable = currentDrawable,
            let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }
        let now = CACurrentMediaTime()
        if let markSource, now - lastMarkRefresh >= Self.markRefreshInterval {
            renderer.marks = markSource(Date())
            lastMarkRefresh = now
        }
        if let lastFrameTime, !pausesRotation { spinTime += now - lastFrameTime }
        lastFrameTime = now
        let time = now - startTime
        updateHoverRings(at: time)
        let size = drawableSize
        renderer.encode(
            into: commandBuffer, pass: pass,
            time: time,
            aspect: Float(size.width / max(size.height, 1)),
            wallTime: Date().timeIntervalSinceReferenceDate,
            spinTime: spinTime)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: Click-through

    /// Only the ball catches clicks. A transparent CAMetalLayer still swallows
    /// clicks at the window-server level, so instead of relying on per-pixel
    /// alpha the window ignores the mouse whenever the pointer is off the ball.
    /// Checked every frame (30 fps): no event monitors, no permissions.
    private func updateClickThrough() {
        guard let window, mouseDownLocation == nil else { return }  // never flip mid-drag
        let inWindow = window.convertPoint(fromScreen: NSEvent.mouseLocation)
        let inView = convert(inWindow, from: nil)
        // Pins can stand out past the ball's clickable disc.
        let ignore = !OrbGeometry.isOnBall(inView, viewSize: bounds.size) && pin(at: inView) == nil
        if window.ignoresMouseEvents != ignore {
            window.ignoresMouseEvents = ignore
        }
    }

    // MARK: Moving

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = NSEvent.mouseLocation
        mouseDownOrigin = window?.frame.origin ?? .zero
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = mouseDownLocation else { return }
        let now = NSEvent.mouseLocation
        let dx = now.x - start.x, dy = now.y - start.y
        if !isDragging {
            guard hypot(dx, dy) >= dragThreshold else { return }
            isDragging = true
        }
        var frame = window.frame
        frame.origin = NSPoint(x: mouseDownOrigin.x + dx, y: mouseDownOrigin.y + dy)
        // Keep it fully on the screen the pointer is on, so it can cross
        // between displays but never hang off an edge.
        let screen = NSScreen.screens.first { NSMouseInRect(now, $0.frame, false) } ?? window.screen
        if let screen {
            frame = OrbPlacement.clamp(frame, to: screen.visibleFrame)
        }
        window.setFrameOrigin(frame.origin)
    }

    override func mouseUp(with event: NSEvent) {
        defer {
            mouseDownLocation = nil
            isDragging = false
        }
        if isDragging {
            onMoved?()
        }
        // A click that didn't move: open the peek if it landed on a pin.
        if !isDragging, let window {
            let inView = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            if let spot = pin(at: inView) {
                let r = spot.hitRadius / 2
                onPinClicked?(spot.sessionID, NSRect(x: spot.centre.x - r, y: spot.centre.y - r, width: 2 * r, height: 2 * r))
            }
        }
    }

    // MARK: Pins and the hover ripple

    /// The pin under `point` (this view's coordinates), if any.
    private func pin(at point: NSPoint) -> PinSpot? {
        OrbPins.hit(point, marks: renderer.marks, spinTime: spinTime, viewSize: bounds.size)
    }

    /// While the pointer rests on the ball, starts a ring under it every
    /// `hoverRingInterval`, and forgets rings that have finished.
    private func updateHoverRings(at time: Double) {
        hoverRings.removeAll { $0.isOver(at: time) }
        defer { renderer.hoverRings = hoverRings }
        guard let window, time - lastHoverRingTime >= OrbLook.hoverRingInterval else { return }
        let inView = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
        guard
            OrbGeometry.isOnBall(inView, viewSize: bounds.size),
            let origin = OrbPins.surfaceDirection(at: inView, spinTime: spinTime, viewSize: bounds.size)
        else { return }
        hoverRings.append(HoverRing(origin: origin, startTime: time))
        if hoverRings.count > OrbLook.maxHoverRings { hoverRings.removeFirst() }
        lastHoverRingTime = time
    }
}
