import Foundation
import simd

/// Anticipation: while any session is waiting on the user, the fluid
/// bristles: many small, sharp spikes rise out of the surface and twitch
/// (`Bristle`), as if it can't wait for an answer. This is the level that
/// drives them. It grows a little with the number of waiting sessions and
/// how long they've waited, pops up within about a third of a second and
/// sinks back, a little slower, once nobody is waiting.
///
/// It never moves the body: the orb doesn't shake, and towers, pins and
/// valleys stay where they are.
public struct Anticipation: Equatable, Sendable {
    /// How strong the bristling is now, 0 (still) to `OrbLook.anticipationMaxLevel`.
    public private(set) var level: Float = 0
    /// The clock time it was last advanced to; nil before the first frame.
    public private(set) var time: Double?

    public init() {}

    /// How strong the bristling wants to be with these marks at `time` (on
    /// the marks' clock): 0 with nobody waiting; 1 for one session that has
    /// just started waiting, a little more for each other waiting session and
    /// as the longest wait drags on, never past `anticipationMaxLevel`.
    public static func target(marks: [Mark], at time: Double) -> Float {
        let waiting = marks.filter { $0.liveState == .waiting && !$0.ended }
        guard !waiting.isEmpty else { return 0 }
        let longest = waiting.map { max(time - ($0.waitingSince ?? time), 0) }.max() ?? 0
        let more = OrbLook.anticipationPerSession * Float(waiting.count - 1)
        let longer = OrbLook.anticipationForWait * Float(min(longest / OrbLook.anticipationFullWait, 1))
        return min(1 + more + longer, OrbLook.anticipationMaxLevel)
    }

    /// Eases the level towards the marks' target at `time`: up quickly
    /// (`anticipationEaseIn`: most of the way within 0.3 s), out slower. Going back in time,
    /// or a gap over `waveMaxCatchUp`, eases from wherever it was as if one
    /// frame had passed, so it never jumps.
    public mutating func advance(to time: Double, marks: [Mark]) {
        let goal = Self.target(marks: marks, at: time)
        let elapsed = self.time.map { time - $0 } ?? 0
        let dt = elapsed > 0 && elapsed <= OrbLook.waveMaxCatchUp ? elapsed : 1.0 / 60
        let tau = goal > level ? OrbLook.anticipationEaseIn : OrbLook.anticipationEaseOut
        if self.time == nil || time != self.time {
            level += (goal - level) * Float(1 - exp(-dt / tau))
            if goal == 0, level < 1e-4 { level = 0 }
        }
        self.time = time
    }
}
