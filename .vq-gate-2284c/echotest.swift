import Foundation
enum G {
    public static func droppingEcho(_ text: String, before: String, transcript: String) -> String {
        let tail = String(before.trimmingCharacters(in: .whitespacesAndNewlines).suffix(80))
        let lastLine = tail.split(separator: "\n", omittingEmptySubsequences: false).last.map(String.init) ?? ""
        for length in stride(from: min(tail.count, text.count), through: 1, by: -1) {
            let ending = tail.suffix(length), start = text.prefix(length)
            guard start.compare(ending, options: .caseInsensitive) == .orderedSame,
                  ending.startIndex == tail.startIndex || tail[tail.index(before: ending.startIndex)].isWhitespace,
                  start.endIndex == text.endIndex || text[start.endIndex].isWhitespace else { continue }
            // Conservative: a marker or label ("[7]", "3.", "-", "Today:"),
            // a name with its comma, or several words. A lone word or a
            // plain number ("2024") could be the writer's own.
            let repeated = words(String(start))
            let marked = start.contains { $0.isPunctuation || $0.isSymbol }
            guard (marked && (length > 1 || String(ending) == lastLine)) || repeated.count > 1,
                  !spoken(repeated, in: transcript) else { return text }
            let rest = text[start.endIndex...].drop { $0.isWhitespace }
            return rest.isEmpty ? text : String(rest)
        }
        let lines = before.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var echo: Substring?
        if let line = lines.dropLast().last(where: { words($0).count >= 4 && text.lowercased().hasPrefix($0.lowercased()) }) {
            echo = text.prefix(line.count)
        } else if lines.last?.wholeMatch(of: listMarker) != nil {
            echo = text.prefixMatch(of: listMarker)?.0
        }
        guard let echo, !spoken(words(String(echo)), in: transcript),
              let next = text[echo.endIndex...].first, next.isWhitespace else { return text }
        let rest = text[echo.endIndex...].drop { $0.isWhitespace }
        return rest.isEmpty ? text : String(rest)
    }

    /// "[4]", "4." or "4)": a numbered line's marker.
    nonisolated(unsafe) private static let listMarker = #/(\[?)(\d{1,3})([\].)])/#

    /// The words open the transcript, after any fillers ("so um hi Priya").
    /// A number also counts when the transcript's first word is that number
    /// spoken ("three" written "3."); "okay, one more thing" after "[1] " does not.
    private static func spoken(_ repeated: [String], in transcript: String) -> Bool {
        guard !repeated.isEmpty else { return false }
        let all = words(transcript)
        let heard = all.prefix(repeated.count + 4)
        if heard.indices.contains(where: { heard[$0...].starts(with: repeated) }) { return true }
        guard let first = all.first, let said = numberWords[first] ?? Int(first) else { return false }
        return repeated.contains { Int($0) == said }
    }

    private static let numberWords: [String: Int] = [
        "zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9,
        "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
        "seventeen": 17, "eighteen": 18, "nineteen": 19, "twenty": 20, "first": 1, "second": 2, "third": 3,
        "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
    ]

    private static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }
}
let doc = try! String(contentsOfFile: "/tmp/vq2284c-doc1.txt", encoding: .utf8)
let before101 = String(doc[..<doc.range(of: "[101] ")!.upperBound])
let raw = "Okay, so I just checked the invoice for Rasmussen Logistics. That's invoice 77231, and the ticket ZEP4410 is assigned to Oyelaran Adebayo. So please follow up with them before Thursday and, um, copy the finance team on it."
let body = "Okay, so I just checked the invoice for Rasmussen Logistics. That's invoice INV-77231, and ticket ZEP-4410 is assigned to Oyelaran Adebayo. So please follow up with them before Thursday and copy the finance team on it."
for c in [body, "[101] " + body, "[26] " + body, "[26]\n" + body, "\n" + body] {
  print(G.droppingEcho(c, before: before101, transcript: raw) == c ? "unchanged" : "CHANGED -> " + G.droppingEcho(c, before: before101, transcript: raw).prefix(60), "::", c.prefix(30).replacingOccurrences(of: "\n", with: "\\n"))
}
