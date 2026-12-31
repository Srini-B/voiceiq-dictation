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
        // Probe outward from the verified boundary. Neither counting nor measuring
        // the entire host line belongs on the drag path when only a few words fit.
        func fits(_ start: String.Index) -> Bool {
            let tail = String(line[start...]) as NSString
            return tail.size(withAttributes: [.font: Self.font]).width <= width - 16
        }
        var start = suffix.startIndex
        var stride = 8
        while start > line.startIndex {
            let probe = line.index(start, offsetBy: -stride, limitedBy: line.startIndex) ?? line.startIndex
            if !fits(probe) { break }
            start = probe
            stride *= 2
        }
        while stride > 1, start > line.startIndex {
            stride /= 2
            if let probe = line.index(start, offsetBy: -stride, limitedBy: line.startIndex), fits(probe) {
                start = probe
            }
        }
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
