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
    /// One element of a walked call page, in walk order: its parent's index and its text.
    struct Node: Equatable {
        var parent: Int?
        var text: String
    }

    /// A name's tile: the element showing the name, and every element in the tile.
    struct Tile: Equatable {
        var tag: Int
        var members: [Int]
    }

    /// Each name tag's tile: the highest element above the tag whose subtree
    /// shows no other name, with every element in it. A name shown twice (a
    /// tile and the participants list) keeps the larger tile; a subtree
    /// holding two names is the grid, not a tile. A subtree of more than half
    /// the page is no tile: with one name on the page (a call with one other
    /// person, a spotlight view) it is the whole window, controls and all,
    /// and the snapshot's active-speaker tag does that job.
    ///
    /// `root` is the page itself (Chrome's web area): only its elements are
    /// tiles, and "half the page" counts only them, not the tabs and toolbar
    /// around it. The user's own tile (`isOwner`) bounds the tiles beside it,
    /// so a row holding it and one other tile is not that tile, and it is
    /// left out of the result. Fewer than two other tiles is no reading: an
    /// unrecognized name ("Guest", a phone number) leaves the one recognized
    /// tile free to take in its cell, speech and all (Neon on 0.11.0).
    static func tiles(_ nodes: [Node], root: Int? = nil, isName: (String) -> Bool,
                      isOwner: (String) -> Bool = { _ in false }) -> [String: Tile] {
        var names = Array(repeating: Set<String>(), count: nodes.count)
        for index in nodes.indices.reversed() {
            let text = nodes[index].text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, isName(text) || isOwner(text) { names[index].insert(text) }
            if let parent = nodes[index].parent, parent < index { names[parent].formUnion(names[index]) }
        }
        var children = Array(repeating: [Int](), count: nodes.count)
        for index in nodes.indices { if let parent = nodes[index].parent, parent < index { children[parent].append(index) } }
        var page = Set(nodes.indices)
        if let root, nodes.indices.contains(root) {
            page = [root]
            var stack = [root]
            while let next = stack.popLast() { page.formUnion(children[next]); stack += children[next] }
        }
        var out: [String: Tile] = [:]
        for index in nodes.indices where names[index].count == 1 && page.contains(index) {
            // Only the top of a one-name subtree; its descendants are inside it.
            if let parent = nodes[index].parent, parent < index, names[parent].count == 1 { continue }
            var members: [Int] = [], stack = [index]
            while let next = stack.popLast() { members.append(next); stack += children[next] }
            let name = names[index].first!
            guard !isOwner(name), members.count * 2 <= page.count, members.count > out[name]?.members.count ?? 0,
                  let tag = members.first(where: { nodes[$0].text.trimmingCharacters(in: .whitespacesAndNewlines) == name })
            else { continue }
            out[name] = Tile(tag: tag, members: members)
        }
        return out.count >= 2 ? out : [:]
    }

    /// Names whose tile changed its look at least `changes` times across
    /// `reads`, six reads 110 to 190 ms apart. A hover is two changes (in and
    /// out) and a mute toggle one; speech keeps changing it. A tile missing
    /// from a read (not read in time) has no change counted there.
    static func speaking(_ reads: [[String: String]], changes: Int = 3) -> [String] {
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
