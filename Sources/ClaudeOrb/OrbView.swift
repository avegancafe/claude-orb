import AppKit
import MetalKit
import OrbKit

/// Draws the orb with Metal and lets clicks outside the ball fall through to
/// whatever is behind. Dragging the ball turns it (`OrbSpin`), cmd-dragging
/// moves the window, and a click drops a rock or opens a pin's peek
/// (`OrbGesture` decides which).
final class OrbView: MTKView, MTKViewDelegate {
    /// Called when a cmd-drag ends, so the window's new position can be saved.
    var onMoved: (() -> Void)?
    /// Called when a drag starts turning the orb (the peek closes, or its
    /// arrow would drift off the pin).
    var onTurnStarted: (() -> Void)?
    /// The marks to draw at a moment. Polled about once a second: erosion is
    /// slow, and a live-state change showing up within a second is plenty.
    /// Nil until the sessions are ready (replayed, and ended ones found).
    var markSource: ((Date) -> [Mark]?)?
    private var hasMarks = false
    private var lastMarkRefresh: CFTimeInterval = -.infinity
    private static let markRefreshInterval: CFTimeInterval = 1

    /// True while the peek is open. The orb's rotation holds while it's set
    /// (so the pin stays under the peek's arrow); the warble and ripples carry on.
    var pausesRotation = false
    /// Called when a click (no drag) lands on a pin, with the pin's session
    /// and a small rect round its head in this view's coordinates.
    var onPinClicked: ((String, NSRect) -> Void)?

    /// The animation clock: time, wall time and the spin (which stands still
    /// while `pausesRotation` is set), stepped on twos when the theme asks.
    private var clock = OrbClock()

    /// The orb's look and motion. Takes effect on the next tick.
    var theme: OrbTheme {
        get { renderer.theme }
        set {
            renderer.theme = newValue
            clock.stepRate = newValue.stepRate
            preferredFramesPerSecond = newValue.framesPerSecond
            needsPose = true
        }
    }
    /// Which model moves the fluid's surface. Takes effect on the next tick.
    var fluidModel: FluidModel {
        get { renderer.fluid.model }
        set {
            renderer.fluid.model = newValue
            needsPose = true
        }
    }
    /// The drawable size the last pose was drawn at, to redraw on a resize.
    private var lastDrawnSize: CGSize = .zero
    /// Set when the marks change, so the next tick draws them.
    private var needsPose = true
    /// The click being pressed, if any: it drops a rock where it lands, as
    /// big as it's pressed, unless it turns into a drag or is on a pin.
    private var clickRipple = ClickRipple()
    /// What the press under way turns into: a turn, a window move or a click.
    private var gesture = OrbGesture()
    /// The orb as the user has turned and flung it.
    private var spin = OrbSpin()

    private let renderer: OrbRenderer
    private let commandQueue: MTLCommandQueue
    private let startTime = CACurrentMediaTime()

    // Drag tracking, in screen coordinates. The window moves under the cursor,
    // so window coordinates would make a window move jitter.
    private var mouseDownLocation: NSPoint?
    private var mouseDownOrigin: NSPoint = .zero
    /// Where the press started, in this view (for the turn's grabbed point).
    private var mouseDownInView: NSPoint = .zero

    init?(orbFrame frame: NSRect, theme: OrbTheme) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else {
            return nil
        }
        let sampleCount = device.supportsTextureSampleCount(4) ? 4 : 1
        do {
            renderer = try OrbRenderer(
                device: device, colorPixelFormat: .bgra8Unorm,
                depthPixelFormat: .depth32Float, sampleCount: sampleCount, theme: theme)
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
        self.theme = theme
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
        let now = CACurrentMediaTime()
        if let markSource, now - lastMarkRefresh >= Self.markRefreshInterval {
            if let marks = markSource(Date()) {
                // The first marks start the fluid at rest: sessions already
                // open stand still rather than all rising at once.
                if !hasMarks { renderer.fluid.restart() }
                hasMarks = true
                renderer.marks = marks
            }
            lastMarkRefresh = now
            needsPose = true
        }
        spin.advance(to: now - startTime)
        let newStep = clock.tick(
            elapsed: now - startTime, wall: { Date().timeIntervalSinceReferenceDate }, spinPaused: pausesRotation,
            spinRate: spin.spinRate)
        renderer.rotation = spin.rotation
        // The turn by hand sloshes the fluid: its acceleration, in the orb's
        // own space, with which way the viewer is.
        let model = OrbRenderer.modelMatrix(
            spinTime: clock.spinTime, rotationSpeed: theme.motion.rotationSpeed, rotation: spin.rotation)
        let alpha = model.transpose * SIMD4<Float>(spin.acceleration, 0)
        let viewer = model.transpose * SIMD4<Float>(0, 0, 1, 0)
        renderer.fluid.setTurn(
            acceleration: SIMD3(alpha.x, alpha.y, alpha.z), towardViewer: SIMD3(viewer.x, viewer.y, viewer.z))
        // On twos: a tick inside the same step would draw the same pose again,
        // so it skips the GPU and the last frame stays on screen. A continuous
        // theme gets a new pose every tick.
        let size = drawableSize
        guard newStep || needsPose || size != lastDrawnSize else { return }
        guard
            let pass = currentRenderPassDescriptor,
            let drawable = currentDrawable,
            let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }
        needsPose = false
        lastDrawnSize = size
        renderer.encode(
            into: commandBuffer, pass: pass,
            time: clock.time,
            aspect: Float(size.width / max(size.height, 1)),
            wallTime: clock.wallTime,
            spinTime: clock.spinTime)
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    // MARK: Click-through

    /// Only the ball catches clicks. A transparent CAMetalLayer still swallows
    /// clicks at the window-server level, so instead of relying on per-pixel
    /// alpha the window ignores the mouse whenever the pointer is off the ball.
    /// Checked every tick (the theme's frame rate, 24 or 30 fps), even ones
    /// that skip drawing: no event monitors, no permissions.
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

    // MARK: Turning, moving and clicking

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    /// A point in this view, in the orb's view units: origin at the ball's
    /// centre, 1 its core radius.
    private func orbPoint(_ inView: NSPoint) -> SIMD2<Float> {
        let side = Double(min(bounds.width, bounds.height))
        let pointsPerUnit = side / 2 * Double(OrbGeometry.projectionScale)
        return SIMD2(
            Float(Double(inView.x - bounds.width / 2) / pointsPerUnit),
            Float(Double(inView.y - bounds.height / 2) / pointsPerUnit))
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownLocation = NSEvent.mouseLocation
        mouseDownOrigin = window?.frame.origin ?? .zero
        let inView = convert(event.locationInWindow, from: nil)
        mouseDownInView = inView
        let onBall = OrbGeometry.isOnBall(inView, viewSize: bounds.size)
        let onPin = pin(at: inView) != nil
        gesture.down(at: NSEvent.mouseLocation, onPin: onPin, onBall: onBall)
        // A press on the bare ball drops a rock when it's let go, unless it
        // turns into a drag; one on a pin opens the peek instead.
        let direction = onBall
            ? OrbPins.surfaceDirection(
                at: inView, spinTime: clock.spinTime, viewSize: bounds.size,
                rotationSpeed: theme.motion.rotationSpeed, rotation: spin.rotation)
            : nil
        clickRipple.pressed(at: direction, onPin: onPin)
    }

    /// Force Touch trackpads report how hard the press is: a firmer press
    /// (or a force click) drops a bigger rock.
    override func pressureChange(with event: NSEvent) {
        clickRipple.pressureChanged(event.pressure, stage: event.stage)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = mouseDownLocation else { return }
        let now = NSEvent.mouseLocation
        if let started = gesture.moved(to: now, command: event.modifierFlags.contains(.command)) {
            clickRipple.dragged()
            if started == .turn {
                spin.begin(at: orbPoint(mouseDownInView), time: CACurrentMediaTime() - startTime)
                onTurnStarted?()
            }
        }
        switch gesture.drag {
        case .turn:
            // The window doesn't move while turning, so view points are steady.
            let inView = convert(window.convertPoint(fromScreen: now), from: nil)
            spin.move(to: orbPoint(inView), time: CACurrentMediaTime() - startTime)
            if theme.stepRate == nil { needsPose = true }  // on twos, the next step draws it
        case .moveWindow:
            var frame = window.frame
            frame.origin = NSPoint(x: mouseDownOrigin.x + now.x - start.x, y: mouseDownOrigin.y + now.y - start.y)
            // Keep it fully on the screen the pointer is on, so it can cross
            // between displays but never hang off an edge.
            let screen = NSScreen.screens.first { NSMouseInRect(now, $0.frame, false) } ?? window.screen
            if let screen {
                frame = OrbPlacement.clamp(frame, to: screen.visibleFrame)
            }
            window.setFrameOrigin(frame.origin)
        case nil:
            break
        }
    }

    override func mouseUp(with event: NSEvent) {
        defer { mouseDownLocation = nil }
        let rock = clickRipple.released()
        switch gesture.up() {
        case .rock:
            if let rock { renderer.fluid.poke(rock) }
        case .peek:
            guard let window else { return }
            let inView = convert(window.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            if let spot = pin(at: inView) {
                let r = spot.hitRadius / 2
                onPinClicked?(spot.sessionID, NSRect(x: spot.centre.x - r, y: spot.centre.y - r, width: 2 * r, height: 2 * r))
            }
        case .turned:
            spin.end(time: CACurrentMediaTime() - startTime)
        case .movedWindow:
            onMoved?()
        case .none:
            break
        }
    }

    // MARK: Pins

    /// The pin under `point` (this view's coordinates), if any.
    private func pin(at point: NSPoint) -> PinSpot? {
        OrbPins.hit(
            point, marks: renderer.marks, heights: renderer.towerHeights, heads: renderer.pinHeads,
            spinTime: clock.spinTime,
            viewSize: bounds.size,
            rotationSpeed: theme.motion.rotationSpeed, rotation: spin.rotation)
    }

}
