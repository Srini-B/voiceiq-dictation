import Foundation

/// Who a call page shows as speaking, read from its own speaking indicator.
///
/// Google Meet animates a speaker's tile while they talk: an equalizer inside
/// it changes its classes about every 100 ms, and stays still otherwise.
/// Hashed class names change with every Meet release, so the reader does not
/// look for them; it counts how often anything inside a tile changes.
/// MEASURED 2026-11-28, Mac mini, Chrome on a Meet-like mock page: read
/// through Accessibility (`AXDOMClassList`), every speaking run showed within
/// one 0.2 s read and nothing else changed.
enum SpeakingTiles {
    /// One element of a walked call page, in walk order: its parent's index,
    /// its text, and its classes.
    struct Node: Equatable {
        var parent: Int?
        var text: String
        var classes: String
    }

    /// Each name tag's tile: the highest element above the tag whose subtree
    /// shows no other name, with every element in it. A name shown twice (a
    /// tile and the participants list) keeps the larger tile; a subtree
    /// holding two names is the grid, not a tile.
    static func tiles(_ nodes: [Node], isName: (String) -> Bool) -> [String: [Int]] {
        var names = Array(repeating: Set<String>(), count: nodes.count)
        for index in nodes.indices.reversed() {
            let text = nodes[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, isName(text) { names[index].insert(text) }
            if let parent = nodes[index].parent, parent < index { names[parent].formUnion(names[index]) }
        }
        var children = Array(repeating: [Int](), count: nodes.count)
        for index in nodes.indices { if let parent = nodes[index].parent, parent < index { children[parent].append(index) } }
        var out: [String: [Int]] = [:]
        for index in nodes.indices where names[index].count == 1 {
            // Only the top of a one-name subtree; its descendants are inside it.
            if let parent = nodes[index].parent, parent < index, names[parent].count == 1 { continue }
            var members: [Int] = [], stack = [index]
            while let next = stack.popLast() { members.append(next); stack += children[next] }
            let name = names[index].first!
            if members.count > out[name]?.count ?? 0 { out[name] = members }
        }
        return out
    }

    /// A tile's look: its elements' classes, in order.
    static func look(_ nodes: [Node], _ members: [Int]) -> String {
        members.map { nodes[$0].classes }.joined(separator: "|")
    }

    /// Names whose tile changed its look at least `changes` times across
    /// `reads`, a few reads 110 to 190 ms apart within one second. One change
    /// is a mute toggle or a hover; speech keeps changing it.
    static func speaking(_ reads: [[String: String]], changes: Int = 2) -> [String] {
        guard let first = reads.first else { return [] }
        return first.keys.filter { name in
            var count = 0
            for (before, after) in zip(reads, reads.dropFirst()) {
                if let a = before[name], let b = after[name], a != b { count += 1 }
            }
            return count >= changes
        }.sorted()
    }
}
