import SwiftUI
import UIKit

/// One run of text, so moving the boundary doesn't move the words under it.
struct DeletePreviewStrip: View {
    let suffix: Substring
    let width: CGFloat
    private static let font = UIFont.systemFont(ofSize: 17)

    var body: some View {
        Text(highlightedLine)
            .font(Font(Self.font))
            .lineLimit(1)
            // Only needed if the deletion itself is wider than the strip.
            .minimumScaleFactor(0.01)
            .padding(.horizontal, 8)
            .accessibilityLabel(suffix.isEmpty ? "No text selected" : "Delete: \(suffix)")
    }

    var highlightedLine: AttributedString {
        let line = suffix.base
        // Find the longest tail that fits, never cutting into the verified suffix.
        var fits = suffix.count
        var upper = line.count
        while fits < upper {
            let count = (fits + upper + 1) / 2
            let tail = String(line.suffix(count)) as NSString
            if tail.size(withAttributes: [.font: Self.font]).width <= width - 16 {
                fits = count
            } else {
                upper = count - 1
            }
        }
        var start = line.suffix(fits).startIndex
        // Drop a clipped first word when another word fits before the highlight.
        if start > line.startIndex, !line[line.index(before: start)].isWhitespace,
           let space = line[start..<suffix.startIndex].firstIndex(where: \.isWhitespace),
           let word = line[space..<suffix.startIndex].firstIndex(where: { !$0.isWhitespace }) {
            start = word
        }
        var text = AttributedString(String(line[start..<suffix.startIndex]))
        var selected = AttributedString(String(suffix))
        selected.backgroundColor = KeyboardPalette.accent
        selected.foregroundColor = KeyboardPalette.onAccent
        text.append(selected)
        return text
    }
}
