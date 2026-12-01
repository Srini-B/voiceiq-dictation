import Foundation

/// What the iPhone keyboard learned about drafts, per place. A place is a
/// host app and a kind of field in it (`key`): nothing a keyboard can read
/// names a site, a page or one field, only the field's traits, so one key
/// can cover fields that behave differently (every page field of a browser
/// has the same key; `activities/2026-12-01-iphone-draft-place.md`). So a
/// key skips drafts only on repeated failure with no clean swap lately, and
/// for a week at most; one clean swap ends it.
public struct DraftPlaces: Codable, Equatable, Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public var lastClean: Date?
        /// The input sessions a draft failed in, and when, newest last.
        public var failures: [Failure] = []
        /// When the record last changed, for the cap.
        public var touched: Date
    }

    public struct Failure: Codable, Equatable, Sendable {
        public let session: UUID
        public let at: Date
    }

    public private(set) var records: [String: Record] = [:]

    /// Keys kept; the least recently changed goes first.
    public static let cap = 64
    /// A clean swap this recent keeps drafts on.
    public static let cleanLasts: TimeInterval = 30 * 24 * 3600
    /// A failure skips drafts this long; then one is tried again.
    public static let failureLasts: TimeInterval = 7 * 24 * 3600
    /// Failures from this many input sessions are needed to skip.
    public static let failingSessions = 2
    private static let failuresKept = 4

    public init() {}

    /// The key of a place: the host app and the field's trait signature.
    public static func key(host: String, traits: String) -> String {
        host + "|" + traits
    }

    /// Whether the keyboard types no draft at `key`: failures from at least
    /// two input sessions, no clean swap in the last 30 days, and the last
    /// failure under 7 days old.
    public func skipsDrafts(_ key: String, now: Date = Date()) -> Bool {
        guard let record = records[key], let last = record.failures.last else { return false }
        if let clean = record.lastClean, now.timeIntervalSince(clean) < Self.cleanLasts { return false }
        return Set(record.failures.map(\.session)).count >= Self.failingSessions
            && now.timeIntervalSince(last.at) < Self.failureLasts
    }

    /// A swap at `key` went in exactly as written.
    public mutating func noteClean(_ key: String, now: Date = Date()) {
        update(key, now: now) { $0.lastClean = now }
    }

    /// A draft at `key` was refused or left a stray copy, in input session `session`.
    public mutating func noteFailure(_ key: String, session: UUID, now: Date = Date()) {
        update(key, now: now) {
            $0.failures.append(Failure(session: session, at: now))
            $0.failures = Array($0.failures.suffix(Self.failuresKept))
        }
    }

    private mutating func update(_ key: String, now: Date, _ change: (inout Record) -> Void) {
        var record = records[key] ?? Record(touched: now)
        change(&record)
        record.touched = now
        records[key] = record
        while records.count > Self.cap, let oldest = records.min(by: { $0.value.touched < $1.value.touched })?.key {
            records[oldest] = nil
        }
    }
}
