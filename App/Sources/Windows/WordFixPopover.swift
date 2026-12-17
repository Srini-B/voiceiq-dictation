import SwiftUI
import VoiceIQCore

struct WordFixPopover: View {
    let word: TranscriptWord
    let names: [String]
    let store: MeetingStore
    let meeting: MeetingID
    let save: (String, Bool) throws -> Bool
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool
    @State private var draft = ""
    @State private var remember = true
    @State private var entries = DictionaryStore().entries()
    @State private var count: Int?
    @State private var failure: String?

    var body: some View {
        let spelling = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let duplicate = entries.contains { entry in
            entry.term.lowercased() == spelling.lowercased() && entry.misspellings.contains { $0.lowercased() == word.heard.lowercased() }
        }
        return VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.s) {
            Text("Fix “\(word.heard)”").font(.headline).lineLimit(2)
            TextField("Correct to…", text: $draft).textFieldStyle(.roundedBorder).focused($focused)
            ForEach(word.suggestions(for: spelling, entries: entries, names: names), id: \.self) { suggestion in
                Button(suggestion) { draft = suggestion; focused = true }.buttonStyle(.link).lineLimit(1)
            }
            Toggle("Add to Dictionary", isOn: $remember).toggleStyle(.checkbox)
            Group {
                if !remember {
                    Text("Change only this occurrence. You can undo it.")
                } else if duplicate {
                    Text("This rule already exists. Clear the checkbox to fix just this occurrence.")
                } else if spelling.count > 60 {
                    Text("Dictionary terms can have up to 60 characters.")
                } else {
                    Text("\(word.heard) → \(spelling.isEmpty ? "…" : spelling)").lineLimit(2)
                }
                if let count {
                    Text(count == 1 ? "Also heard in 1 other meeting" : "Also heard in \(count) other meetings")
                } else {
                    Text("Checking other meetings…")
                }
            }
            .font(.callout).foregroundStyle(.secondary)
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    do {
                        if try !save(spelling, remember) { failure = "The line changed. Reopen it to try again." }
                    } catch { failure = error.localizedDescription }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(spelling.isEmpty || spelling == word.heard || (remember && (duplicate || spelling.count > 60)))
            }
        }
        .padding().frame(width: 300)
        .onAppear { focused = true }
        .task {
            let scan = Task.detached(priority: .utility) { [store, word, meeting] in
                store.otherMeetingCount(with: word, excluding: meeting)
            }
            count = await withTaskCancellationHandler { await scan.value } onCancel: { scan.cancel() }
        }
    }
}
