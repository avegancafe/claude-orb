import CoreGraphics
import Foundation

/// What a press on the orb turns into. Plain drag turns the orb, cmd-drag
/// moves the window, and a press that doesn't move is a click: on a tower it
/// makes the tower wiggle, on the bare ball it drops a rock.
///
/// Which drag it is gets decided when the pointer first moves past
/// `threshold`, from whether cmd is held then, so pressing cmd a moment
/// after the button still moves the window.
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

    /// Moves shorter than this (points) stay a click.
    public static let threshold: CGFloat = 3

    struct Press: Equatable, Sendable {
        var start: CGPoint
        /// The tower pressed, hit-tested once at the press, so a tower
        /// that rattles away before release still wiggles.
        var tower: TowerSpot?
        var onBall: Bool
        var drag: Drag?
    }
    private(set) var press: Press?

    public init() {}

    /// The drag under way, if the press has become one.
    public var drag: Drag? { press?.drag }

    /// The button went down at `point` (screen points), on `tower` if any.
    public mutating func down(at point: CGPoint, tower: TowerSpot?, onBall: Bool) {
        press = Press(start: point, tower: tower, onBall: onBall)
    }

    /// The pointer moved to `point` with cmd held or not. Returns the drag
    /// when this move starts one (once, the moment it crosses `threshold`);
    /// nil otherwise.
    public mutating func moved(to point: CGPoint, command: Bool) -> Drag? {
        guard var current = press, current.drag == nil else { return nil }
        guard hypot(point.x - current.start.x, point.y - current.start.y) >= Self.threshold else { return nil }
        let drag: Drag = command ? .moveWindow : .turn
        current.drag = drag
        press = current
        return drag
    }

    /// The button came up.
    public mutating func up() -> Outcome {
        defer { press = nil }
        guard let current = press else { return .none }
        switch current.drag {
        case .turn: return .turned
        case .moveWindow: return .movedWindow
        case nil:
            if let tower = current.tower { return .wiggle(tower) }
            return current.onBall ? .rock : .none
        }
    }
}
