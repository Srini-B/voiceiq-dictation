import Foundation

public struct TranscriptWord: Sendable, Identifiable {
    public struct ID: Hashable, Sendable {
        let segment: TranscriptSegment.ID
        let text: String
        let range: NSRange
    }

    public let id: ID
    public let segment: TranscriptSegment
    public let heard: String
    private let range: Range<String.Index>

    private static let words = try! NSRegularExpression(pattern: #"[\p{L}\p{N}][\p{L}\p{M}\p{N}]*(?:['’\-][\p{L}\p{N}][\p{L}\p{M}\p{N}]*)*"#)

    public init?(_ segment: TranscriptSegment, utf16Offset: Int) {
        let text = segment.text
        let all = NSRange(location: 0, length: text.utf16.count)
        guard let match = Self.words.matches(in: text, range: all).first(where: { NSLocationInRange(utf16Offset, $0.range) }),
              let range = Range(match.range, in: text) else { return nil }
        id = ID(segment: segment.id, text: text, range: match.range)
        self.segment = segment
        self.range = range
        heard = String(text[range])
    }

    public func replacing(with spelling: String) -> String {
        segment.text.replacingCharacters(in: range, with: spelling)
    }

    func occurs(in text: String) -> Bool {
        guard text.range(of: heard, options: .caseInsensitive) != nil else { return false }
        return Self.words.matches(in: text, range: NSRange(location: 0, length: text.utf16.count)).contains { match in
            (text as NSString).substring(with: match.range).caseInsensitiveCompare(heard) == .orderedSame
        }
    }

    public func suggestions(for typed: String, entries: [DictionaryEntry], names: [String]) -> [String] {
        let query = (typed.isEmpty ? heard : typed).lowercased()
        guard query.count <= 60 else { return [] }
        var seen = Set<String>()
        let known = entries.filter { $0.hears(heard) }.map(\.term)
        let candidates = known + entries.map(\.term) + names + names.flatMap { $0.split(whereSeparator: \.isWhitespace).map(String.init) }
        var ranked: [(term: String, score: Int)] = []
        for term in candidates where !term.isEmpty && term != heard && term.count <= 60 {
            let key = term.lowercased()
            guard seen.insert(key).inserted else { continue }
            if typed.isEmpty && known.contains(term) {
                ranked.append((term, -1))
            } else if !typed.isEmpty && key.hasPrefix(query) {
                ranked.append((term, 0))
            } else if let distance = SoundAlikeSpelling.editDistance(query, key, limit: query.count < 5 ? 1 : 2) {
                ranked.append((term, distance))
            }
        }
        return ranked.sorted { ($0.score, $0.term) < ($1.score, $1.term) }.prefix(3).map(\.term)
    }
}

extension MeetingStore {
    public func otherMeetingCount(with word: TranscriptWord, excluding id: MeetingID) -> Int {
        var count = 0
        for (meta, folder) in listWithFolders() where meta.id != id {
            if Task.isCancelled { break }
            let url = folder.appendingPathComponent("transcript.json")
            if let lines = try? load([TranscriptSegment].self, from: url), lines.contains(where: { word.occurs(in: $0.text) }) {
                count += 1
            }
        }
        return count
    }
}
