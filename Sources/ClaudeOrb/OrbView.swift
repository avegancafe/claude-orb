import AppKit
import MetalKit
import OrbKit

/// Draws the orb with Metal and lets clicks outside the ball fall through to
/// whatever is behind. Dragging the ball turns it (`OrbSpin`), cmd-dragging
/// moves the window, and a click drops a rock or wiggles a tower
/// (`OrbGesture` decides which).
final class OrbView: MTKView, MTKViewDelegate {
    /// Called when a cmd-drag ends, so the window's new position can be saved.
    var onMoved: (() -> Void)?
    /// The marks to draw at a moment. Polled about once a second: erosion is
    /// slow, and a live-state change showing up within a second is plenty.
    /// Nil until the sessions are ready (replayed, and ended ones found).
    var markSource: ((Date) -> [Mark]?)?
    private var hasMarks = false
    private var lastMarkRefresh: CFTimeInterval = -.infinity
    private static let markRefreshInterval: CFTimeInterval = 1

    /// The animation clock: time, wall time and the spin, stepped on twos
    /// when the theme asks.
    private var clock = OrbClock()
    /// For a stepped theme (Cel): ones, twos or threes, from what's moving.
    private var cadence = OrbCadence()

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
    /// The spin's clock as last drawn. A stepped theme holds its pose within
    /// a step, but its spin moves on through one, and that alone needs a
    /// frame: the orb turns smoothly while the fluid steps.
    private var lastDrawnSpin: Double = -.infinity
    /// Set when the marks change, so the next tick draws them.
    private var needsPose = true
    /// The click being pressed, if any: it drops a rock where it lands, as
    /// big as it's pressed, unless it turns into a drag or is on a tower.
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
        if theme.stepRate != nil {
            let towerSpeed = renderer.marks.map { abs(renderer.fluid.towerSpeed($0.sessionID)) }.max() ?? 0
            // How fast the orb's own surface is moving, wherever it moves
            // fastest: the fluid itself, its fastest tower, and the hand's
            // turn. The cadence steps on that, so a fast action — a crater,
            // a snap-back, a fling — gets ones where twos would strobe, and
            // ordinary motion holds on twos, which is what makes a boop read
            // as animation rather than as a slower orb.
            let moved = max(renderer.fluid.fastestSpeed, max(towerSpeed, spin.turnSpeed))
            clock.stepRate = cadence.update(now: now, moved: moved, dragging: spin.isDragging)
        }
        let newStep = clock.tick(
            elapsed: now - startTime, wall: { Date().timeIntervalSinceReferenceDate },
            spinRate: spin.spinRate)
        renderer.rotation = spin.rotation
        renderer.pixelsPerPoint = Float(window?.backingScaleFactor ?? 2)
        // The turn by hand sloshes the fluid: its acceleration, in the orb's
        // own space, with which way the viewer is.
        let model = OrbRenderer.modelMatrix(
            spinTime: clock.spinTime, rotationSpeed: theme.motion.rotationSpeed, rotation: spin.rotation)
        let alpha = model.transpose * SIMD4<Float>(spin.acceleration, 0)
        let viewer = model.transpose * SIMD4<Float>(0, 0, 1, 0)
        renderer.fluid.setTurn(
            acceleration: SIMD3(alpha.x, alpha.y, alpha.z), towardViewer: SIMD3(viewer.x, viewer.y, viewer.z))
        // On twos: a tick inside the same step would draw the same pose again,
        // so it skips the GPU and the last frame stays on screen — unless the
        // spin has moved, which it does every tick, so a stepped theme still
        // turns smoothly. A continuous theme gets a new pose every tick.
        let size = drawableSize
        guard newStep || needsPose || size != lastDrawnSize || clock.spinTime != lastDrawnSpin else { return }
        guard
            let pass = currentRenderPassDescriptor,
            let drawable = currentDrawable,
            let commandBuffer = commandQueue.makeCommandBuffer()
        else { return }
        needsPose = false
        lastDrawnSize = size
        lastDrawnSpin = clock.spinTime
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
        // Towers can stand out past the ball's clickable disc; the space
        // round them still passes clicks through.
        let ignore = !OrbGeometry.isOnBall(inView, viewSize: bounds.size) && tower(at: inView) == nil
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
        let tower = tower(at: inView)
        gesture.down(at: NSEvent.mouseLocation, tower: tower, onBall: onBall)
        // A press on the bare ball drops a rock when it's let go, unless it
        // turns into a drag; one on a tower wiggles it instead.
        let direction = onBall
            ? OrbGeometry.surfaceDirection(
                at: inView, spinTime: clock.spinTime, viewSize: bounds.size,
                rotationSpeed: theme.motion.rotationSpeed, rotation: spin.rotation)
            : nil
        clickRipple.pressed(at: direction, onTower: tower != nil)
    }

    /// Force Touch trackpads report how hard the press is: a firmer press
    /// (or a force click) drops a bigger rock.
    override func pressureChange(with event: NSEvent) {
        clickRipple.pressureChanged(event.pressure, stage: event.stage)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = mouseDownLocation else { return }
        let now = NSEvent.mouseLocation
        if gesture.moved(to: now, command: event.modifierFlags.contains(.command)) == .turn {
            spin.begin(at: orbPoint(mouseDownInView), time: CACurrentMediaTime() - startTime)
        }
        // Once the pointer is past a click's wobble the press is a drag: no
        // rock when the button comes up. Before that the ripple keeps its
        // press, so a mouse click that shifted a few points still boops.
        if gesture.drag != nil, !gesture.isStillAClick { clickRipple.dragged() }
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
            cadence.impact(at: CACurrentMediaTime())
        case .wiggle(let spot):
            renderer.wiggle(spot)
            cadence.impact(at: CACurrentMediaTime())
            needsPose = true
        case .turned:
            spin.end(time: CACurrentMediaTime() - startTime)
        case .movedWindow:
            onMoved?()
        case .none:
            break
        }
    }

    // MARK: Towers

    /// The tower under `point` (this view's coordinates), if any, where it
    /// was last drawn.
    private func tower(at point: NSPoint) -> TowerSpot? {
        OrbTowers.hit(
            point, marks: renderer.marks, heights: renderer.towerHeights, tips: renderer.towerTips,
            spinTime: clock.spinTime, viewSize: bounds.size, towerWidthScale: theme.towerWidthScale,
            rotationSpeed: theme.motion.rotationSpeed, rotation: spin.rotation)
    }
}
