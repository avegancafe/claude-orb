import CoreGraphics
import Foundation

/// What a press on the orb turns into. Plain drag turns the orb, cmd-drag
/// moves the window, and a press that doesn't move is a click: on a tower it
/// makes the tower wiggle, on the bare ball it drops a rock.
///
/// Which drag it is gets decided when the pointer first moves past
/// `threshold`, from whether cmd is held then, so pressing cmd a moment
/// after the button still moves the window. A press that never goes further
/// than `clickSlop`, though, comes up a click however it was read on the
/// way: that much movement is a mouse's hand settling, not a drag.
public struct OrbGesture: Equatable, Sendable {
    public enum Drag: Equatable, Sendable {
        /// Turn the orb under the pointer (`OrbSpin`).
        case turn
        /// Move the window (cmd held).
        case moveWindow
    }

    /// What a press came to when the button went up.
    public enum Outcome: Equatable, Sendable {
        /// A click on a tower: wiggle it (`TowerWiggles`).
        case wiggle(TowerSpot)
        /// A click on the bare ball: drop a rock (`ClickRipple`).
        case rock
        /// A drag that turned the orb.
        case turned
        /// A cmd-drag that moved the window (save its new place).
        case movedWindow
        /// Nothing: no press, or a click on neither.
        case none
    }

    /// Moves shorter than this (points) stay a click; past it the drag
    /// starts, the moment the pointer crosses it.
    public static let threshold: CGFloat = 3

    /// A press that never went further than this (points) is still a click
    /// when the button comes up, even though it crossed `threshold` and
    /// started a drag on the way. A mouse shifts a few points as the button
    /// goes down and the hand settles; a trackpad click barely moves at all.
    /// Without the slack that wobble swallowed the click: the orb turned a
    /// hair and no rock fell.
    public static let clickSlop: CGFloat = 12

    struct Press: Equatable, Sendable {
        var start: CGPoint
        /// The tower pressed, hit-tested once at the press, so a tower
        /// that rattles away before release still wiggles.
        var tower: TowerSpot?
        var onBall: Bool
        var drag: Drag?
        /// The furthest the pointer has been from `start` (points), so a
        /// press that wandered out and back still reads as the drag it was.
        var farthest: CGFloat = 0
    }
    private(set) var press: Press?

    public init() {}

    /// The drag under way, if the press has become one.
    public var drag: Drag? { press?.drag }

    /// Whether the press under way could still come up a click: the pointer
    /// has never been further than `clickSlop`, so what it did is the hand
    /// settling, not a drag.
    public var isStillAClick: Bool { press.map { $0.farthest <= Self.clickSlop } ?? false }

    /// The button went down at `point` (screen points), on `tower` if any.
    public mutating func down(at point: CGPoint, tower: TowerSpot?, onBall: Bool) {
        press = Press(start: point, tower: tower, onBall: onBall)
    }

    /// The pointer moved to `point` with cmd held or not. Returns the drag
    /// when this move starts one (once, the moment it crosses `threshold`);
    /// nil otherwise.
    public mutating func moved(to point: CGPoint, command: Bool) -> Drag? {
        guard var current = press else { return nil }
        let moved = hypot(point.x - current.start.x, point.y - current.start.y)
        current.farthest = max(current.farthest, moved)
        defer { press = current }
        guard current.drag == nil, moved >= Self.threshold else { return nil }
        let drag: Drag = command ? .moveWindow : .turn
        current.drag = drag
        return drag
    }

    /// The button came up.
    public mutating func up() -> Outcome {
        defer { press = nil }
        guard let current = press else { return .none }
        switch current.drag {
        // A turn whose pointer never went past the wobble is a click that
        // wobbled: the turn it made was a few points, and the click stands.
        case .turn where !isStillAClick: return .turned
        case .moveWindow: return .movedWindow
        case .turn, nil:
            if let tower = current.tower { return .wiggle(tower) }
            return current.onBall ? .rock : .none
        }
    }
}
