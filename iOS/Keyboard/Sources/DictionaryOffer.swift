import SwiftUI
import UIKit
import VoiceIQBridge

/// Offers to add a word to the dictionary: the text selected in the field
/// the keyboard is typing into, or, for text selected anywhere else (a web
/// page, a message), what the user just copied.
///
/// A keyboard sees only its own field. Text selected elsewhere reaches it
/// through the clipboard, so a fresh copy is offered once, on the next
/// keyboard appearance, until the user types, moves the cursor or goes to
/// another field. The app does the adding (`DictionaryBridge`).
@MainActor
final class DictionaryOffer: ObservableObject {
    enum Offer: Equatable {
        case selection(String, saved: Bool)
        case copied
    }

    @Published private(set) var feedback: String?
    @Published private var enabled = false
    @Published private var copiedPending = false

    private let store = SharedStore.shared
    /// Added from this keyboard and not yet in the app's published list.
    private var justAdded: Set<String> = []
    private var feedbackTask: Task<Void, Never>?
    /// The field as it was once the keyboard was on screen: the text around
    /// the cursor, the selection and the field. Any other reading means the
    /// user moved on. Nil until then, since hosts report the field while
    /// the keyboard comes up.
    private var shownField: [String?]?
    private static let seenPasteboardKey = "seenPasteboardChangeCount"

    func appeared(hasFullAccess: Bool) {
        // Without Full Access nothing reaches the app, and reading the
        // clipboard is not allowed.
        enabled = hasFullAccess
        shownField = nil
        let pasteboard = UIPasteboard.general
        let seen = UserDefaults.standard.object(forKey: Self.seenPasteboardKey) as? Int
        copiedPending = hasFullAccess
            && pasteboard.changeCount != seen
            && pasteboard.changeCount != store.appPasteboardChangeCount
            && pasteboard.hasStrings
    }

    /// The keyboard is on screen and its host connected.
    func shown(in field: UITextDocumentProxy) {
        shownField = Self.reading(of: field)
    }

    /// The host reported its text or selection: a copy is offered only
    /// while the field is as the keyboard found it.
    func hostChanged(_ field: UITextDocumentProxy) {
        guard let shownField, Self.reading(of: field) != shownField else { return }
        endCopied()
    }

    /// This keyboard is about to edit the field: a key, a cursor move, a
    /// dictation. iOS does not report a keyboard's own edits to it.
    func willEdit() {
        endCopied()
    }

    /// A copy is offered on one appearance only.
    func disappeared() {
        endCopied()
    }

    private func endCopied() {
        guard copiedPending else { return }
        markPasteboardSeen()
        copiedPending = false
    }

    private static func reading(of field: UITextDocumentProxy) -> [String?] {
        [field.documentContextBeforeInput, field.documentContextAfterInput, field.selectedText,
         TypingLogTraits.documentIdentifier(of: field)?.uuidString]
    }

    /// The offer for the text selected in the field now. Not kept: iOS does
    /// not report the keyboard's own edits, so a kept offer outlived the
    /// selection that typing, Delete or a cursor move ended.
    func offer(selection: String) -> Offer? {
        guard enabled else { return nil }
        if let term = DictionaryAddition.candidate(from: selection) {
            return .selection(term, saved: isSaved(term))
        }
        return copiedPending ? .copied : nil
    }

    func add(_ term: String) {
        guard !isSaved(term) else { return }
        save(term)
    }

    /// The clipboard's text, handed over by the system paste button: iOS
    /// lets a keyboard read another app's copy only through that button.
    func addCopied(_ strings: [String]) {
        endCopied()
        if let term = DictionaryAddition.candidate(from: strings.first) {
            isSaved(term) ? show("“\(term)” is already in your Dictionary") : save(term)
        } else {
            show("Copy a word or name of up to 60 characters")
        }
    }

    private func isSaved(_ term: String) -> Bool {
        let key = term.lowercased()
        return justAdded.contains(key) || store.dictionaryTerms.contains(key)
    }

    private func save(_ term: String) {
        store.requestDictionaryAddition(term)
        justAdded.insert(term.lowercased())
        KeyboardLog.note("dictionary word queued")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        show("Added “\(term)” to your Dictionary")
    }

    private func markPasteboardSeen() {
        UserDefaults.standard.set(UIPasteboard.general.changeCount, forKey: Self.seenPasteboardKey)
    }

    private func show(_ text: String) {
        feedback = text
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            guard !Task.isCancelled else { return }
            self?.feedback = nil
        }
    }
}

/// The offer as a small capsule under the mic bar.
struct DictionaryOfferChip: View {
    static let height: CGFloat = 36

    @ObservedObject var offer: DictionaryOffer
    /// The text selected in the field, as the typing controller last read it.
    let selection: String

    var body: some View {
        let current = offer.offer(selection: selection)
        Group {
            if let feedback = offer.feedback {
                Label(feedback, systemImage: "checkmark")
                    .foregroundStyle(.secondary)
            } else if current == .copied {
                // iOS fixes the paste button at about 34pt tall, whatever
                // the control size, so the capsule is sized to hold it.
                // The whole label where it fits, else a shorter one. On a
                // keyboard too narrow for even that (320 pt, Larger Text) the
                // short label gives way at its end rather than push the row
                // wider: never a label cut in the middle.
                ViewThatFits(in: .horizontal) {
                    copiedChip("Add copied text to Dictionary", whole: true)
                    copiedChip("Add to Dictionary", whole: true)
                    copiedChip("Add to Dictionary", whole: false)
                }
            } else if case .selection(let term, let saved)? = current {
                Button { offer.add(term) } label: {
                    Label(saved ? "“\(term)” is in your Dictionary" : "Add “\(term)” to Dictionary", systemImage: saved ? "checkmark" : "plus")
                        .padding(.horizontal, 12)
                        .frame(height: 26)
                        .background(Capsule().fill(Color(.secondarySystemFill)))
                }
                .buttonStyle(.plain)
                .foregroundStyle(saved ? Color.secondary : Color.primary)
                .disabled(saved)
            }
        }
        .font(.system(size: 13, weight: .medium))
        .labelStyle(.titleAndIcon)
        .lineLimit(1)
        .truncationMode(.middle)
        .frame(maxWidth: 320)
    }

    private func copiedChip(_ title: LocalizedStringKey, whole: Bool) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .fixedSize(horizontal: whole, vertical: false)
                .truncationMode(.tail)
            // The system paste button: the only way a keyboard may
            // read what another app copied, and it asks nothing.
            PasteButton(payloadType: String.self) { strings in
                Task { @MainActor in offer.addCopied(strings) }
            }
            .labelStyle(.iconOnly)
            .buttonBorderShape(.capsule)
            .controlSize(.small)
            // The button is the offer: where room runs out the label
            // gives way, never the button (320 pt, Larger Text).
            .fixedSize()
        }
        .padding(.leading, 14)
        .padding(.trailing, 1)
        .frame(height: DictionaryOfferChip.height)
        .background(Capsule().fill(Color(.secondarySystemFill)))
    }
}

