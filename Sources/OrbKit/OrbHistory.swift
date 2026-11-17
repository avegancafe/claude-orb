import Foundation
import simd

// PROVISIONAL: "What's in the history file?"
// The whole format below (its fields, its date encoding, its version rules)
// is a first cut until that decision is settled.

/// The full record of sessions and their marks: what the history file holds,
/// and what Export History writes.
///
/// Live state isn't kept. Loaded sessions come back done, and new events wake
/// them as usual.
public struct OrbHistory: Equatable, Sendable {
    /// The format this app writes. Files with a higher version are refused, so
    /// an older app never silently drops fields a newer one wrote.
    public static let currentVersion = 1

    public var version: Int
    public var exportedAt: Date
    public var sessions: [SessionRecord]

    public init(version: Int = OrbHistory.currentVersion, exportedAt: Date, sessions: [SessionRecord]) {
        self.version = version
        self.exportedAt = exportedAt
        self.sessions = sessions
    }
}

public enum HistoryError: Error, Equatable {
    /// Written by a newer version of the app.
    case newerVersion(Int)
    /// Not a history file this app can read.
    case unreadable
}

/// One session as the history file stores it.
public struct SessionRecord: Codable, Equatable, Sendable {
    public var id: String
    /// Unit vector `[x, y, z]`: where the session's marks sit on the orb.
    public var anchor: [Double]
    public var cwd: String?
    public var startedAt: Date
    public var lastEventAt: Date
    /// `lastEventAt` at full precision, in nanoseconds since 1970. Replayed
    /// events at or before it are already counted. Optional so a hand-written
    /// or older file still loads; it's then derived from `lastEventAt`.
    public var lastEventNanos: UInt64?
    public var endedAt: Date?
    /// Whether it ended with an explicit SessionEnd. Optional so an older
    /// file still loads; missing means the end was inferred.
    public var endedBySessionEnd: Bool?
    public var questionCount: Int
    public var questionTimes: [Date]
    public var workSeconds: Double
    public var lastQuestion: String?
    public var parentPID: Int32

    public init(_ session: OrbSession) {
        id = session.id
        anchor = [session.anchor.x, session.anchor.y, session.anchor.z]
        cwd = session.cwd
        startedAt = session.startedAt
        lastEventAt = session.lastEventAt
        lastEventNanos = session.lastEventNanos
        endedAt = session.endedAt
        endedBySessionEnd = session.endedAt == nil ? nil : session.endedBySessionEnd
        questionCount = session.questionCount
        questionTimes = session.questionTimes
        workSeconds = session.workSeconds
        lastQuestion = session.lastQuestion
        parentPID = session.parentPID
    }

    /// The session this record describes, done and not waiting. Nil when the
    /// record can't be used (an empty id, or an anchor that isn't a direction).
    public var session: OrbSession? {
        guard !id.isEmpty, anchor.count == 3, anchor.allSatisfy(\.isFinite) else { return nil }
        let vector = SIMD3(anchor[0], anchor[1], anchor[2])
        let length = simd_length(vector)
        guard length > 1e-9 else { return nil }

        // Anchors never move: keep a stored unit vector bit for bit, and only
        // normalize one that was edited by hand.
        let anchor = abs(length - 1) < 1e-9 ? vector : vector / length
        var session = OrbSession(id: id, anchor: anchor, at: startedAt, parentPID: parentPID, cwd: cwd)
        session.lastEventAt = lastEventAt
        session.lastEventNanos = lastEventNanos ?? UInt64(max(0, lastEventAt.timeIntervalSince1970) * 1e9)
        session.endedBySessionEnd = endedBySessionEnd ?? false
        // An inferred end before the session's last event was already undone
        // by that event (older versions missed this).
        if let endedAt, session.endedBySessionEnd || endedAt >= lastEventAt { session.endedAt = endedAt }
        session.questionCount = max(0, questionCount)
        session.questionTimes = questionTimes
        session.workSeconds = max(0, workSeconds)
        session.lastQuestion = lastQuestion
        session.liveState = .done
        session.waitingSince = nil
        return session
    }
}

// MARK: - Encoding

extension OrbHistory: Codable {
    private enum CodingKeys: String, CodingKey {
        case version, exportedAt, sessions
    }

    /// Dates are seconds since 1970 as JSON numbers: exact to round-trip,
    /// unlike ISO 8601 strings, which drop sub-second precision.
    static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .secondsSince1970
        return encoder
    }

    static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }

    public func encoded() throws -> Data {
        try Self.makeEncoder().encode(self)
    }

    /// Reads a history file. Checks the version before anything else, so a
    /// newer file is refused as newer rather than as unreadable.
    public static func decode(_ data: Data) throws -> OrbHistory {
        struct Header: Decodable { var version: Int }
        let decoder = makeDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.version >= 1 else {
            throw HistoryError.unreadable
        }
        guard header.version <= currentVersion else { throw HistoryError.newerVersion(header.version) }
        do {
            return try decoder.decode(OrbHistory.self, from: data)
        } catch {
            throw HistoryError.unreadable
        }
    }
}
