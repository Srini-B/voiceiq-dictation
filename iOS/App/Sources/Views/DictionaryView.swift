import SwiftUI
import UniformTypeIdentifiers
import VoiceIQCore

/// Settings › Dictionary, as on the Mac: search, add with "Heard as", the
/// user's words and the auto-learned ones (learned from fixes to dictations on
/// the Mac and in the iPhone keyboard, synced through iCloud), prioritized words, and CSV
/// import and export.
struct DictionaryView: View {
    private let store = DictionaryStore()
    @State private var entries: [DictionaryEntry] = []
    @State private var newTerm = ""
    @State private var misspelling = ""
    @State private var search = ""
    @State private var feedback: String?
    @State private var importing = false
    @State private var editing: DictionaryEntry?
    @State private var exporting = false

    var body: some View {
        Form {
            Section {
                // Labels beside the fields stay once they are filled in, so the
                // two can't be typed into each other's field.
                LabeledContent("Write it as") {
                    TextField("Write it as", text: $newTerm, prompt: Text("e.g. Kubernetes"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                LabeledContent("Heard as") {
                    TextField("Heard as", text: $misspelling, prompt: Text("Optional, e.g. cooper netties"))
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                HStack {
                    if let feedback {
                        Text(feedback).font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.muted)
                    }
                    Spacer()
                    Button("Add", action: add)
                        .buttonStyle(.compactPrimary)
                        .disabled(newTerm.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } footer: {
                if DictionaryStore.prioritizingMatters(entries) {
                    Text("Swipe right on a word to prioritize it. Each dictation uses up to \(DictionaryStore.vocabularyCap) of your words, prioritized ones first.")
                }
            }
            if !manual.isEmpty {
                Section {
                    ForEach(manual) { row($0) }
                } header: { SettingsSectionHeader("Dictionary") }
            }
            if !auto.isEmpty {
                Section {
                    ForEach(auto) { row($0) }
                } header: { SettingsSectionHeader("Auto-learned") } footer: {
                    Text("Learned from your fixes to dictations on the Mac and iPhone. Swipe left to remove one.")
                }
            }
            Section {
                Text("\(entries.count) \(entries.count == 1 ? "word" : "words")")
                    .font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.muted)
            }
        }
        .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search your dictionary")
        .settingsPage(title: "Dictionary", keyboard: true)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Import CSV…", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Export CSV…", systemImage: "square.and.arrow.up") { exporting = true }
                        .disabled(entries.isEmpty)
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityLabel("Import or export")
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .plainText]) { result in
            importCSV(result)
        }
        .fileExporter(isPresented: $exporting, document: CSVDocument(text: store.exportCSV()),
                      contentType: .commaSeparatedText, defaultFilename: "voiceiq-dictionary") { result in
            if case .success = result { show("Exported \(entries.count) \(entries.count == 1 ? "word" : "words")") }
        }
        .sheet(item: $editing) { entry in
            DictionaryEntryEditor(entry: entry) { term, heardAs, starred in
                guard store.edit(id: entry.id, term: term, heardAs: heardAs, starred: starred) else { return false }
                reload()
                return true
            }
        }
        .onAppear(perform: reload)
        // Words added from the keyboard or synced from the Mac arrive while
        // the page is open.
        .onReceive(NotificationCenter.default.publisher(for: .gtDictionaryDidChange).receive(on: RunLoop.main)) { _ in reload() }
    }

    private var filtered: [DictionaryEntry] {
        let sorted = entries.sorted {
            if $0.starred != $1.starred { return $0.starred }
            return $0.createdAt > $1.createdAt
        }
        guard !search.isEmpty else { return sorted }
        return sorted.filter {
            $0.term.localizedCaseInsensitiveContains(search)
                || $0.heardAs.contains { $0.localizedCaseInsensitiveContains(search) }
        }
    }

    private var manual: [DictionaryEntry] { filtered.filter { $0.source == .manual } }
    private var auto: [DictionaryEntry] { filtered.filter { $0.source == .auto } }

    private func row(_ entry: DictionaryEntry) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                Text(entry.term).font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.ink)
                if !entry.heardAs.isEmpty {
                    Text("Heard as " + entry.heardAs.map { "“\($0)”" }.joined(separator: ", "))
                        .font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.muted)
                }
            }
            Spacer()
            if entry.starred {
                Text("Prioritized").font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.accent)
            }
        }
        // Every row action is a swipe (as Home and Notes): prioritizing and
        // editing on the leading edge, deleting on the trailing one.
        .swipeActions(edge: .leading) {
            // A prioritized word goes first in the list sent with each dictation.
            Button(entry.starred ? "Don't Prioritize" : "Prioritize",
                   systemImage: entry.starred ? "pin.slash" : "pin") {
                store.toggleStar(id: entry.id)
                reload()
            }
            .tint(Theme.Colors.swipeAccent)
            Button("Edit", systemImage: "pencil") { editing = entry }
                .tint(Theme.Colors.swipeNeutral)
        }
        .swipeActions(edge: .trailing) {
            Button("Delete", systemImage: "trash", role: .destructive) {
                store.remove(id: entry.id)
                reload()
            }
            // The list's accent tint would turn it blue (#189).
            .tint(.red)
        }
    }

    private func add() {
        let trimmed = newTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        let wrong = misspelling.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let existing = entries.first { $0.term.lowercased() == trimmed.lowercased() }
        guard store.add(term: trimmed, misspelling: wrong.isEmpty ? nil : wrong) else {
            show(trimmed.count > 60 ? "Keep terms under 60 characters"
                : wrong.isEmpty ? "Already in your dictionary"
                : "\(existing?.term ?? trimmed) is already heard as “\(wrong)”")
            return
        }
        if let existing { show("\(existing.term) is now also heard as “\(wrong)”") }
        newTerm = ""
        misspelling = ""
        reload()
    }

    private func importCSV(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else { return }
        Task {
            // A GCD thread, not the cooperative pool: the coordinated read
            // blocks until the provider has the file.
            let read = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: Self.coordinatedText(url))
                }
            }
            guard let csv = read else {
                show("Couldn't read that file")
                return
            }
            let count = store.importCSV(csv)
            reload()
            show(count == 0 ? "Nothing new to import" : "Imported \(count) \(count == 1 ? "word" : "words")")
        }
    }

    /// The picked file read in place, coordinated, so a file in iCloud Drive not yet
    /// downloaded, or on another file provider, is fetched first instead of failing
    /// (Hex 37959a415, MIT). Off the main actor: the provider may take a while.
    nonisolated private static func coordinatedText(_ url: URL) -> String? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var text: String?
        var error: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { readable in
            text = try? String(contentsOf: readable, encoding: .utf8)
        }
        return text
    }

    private func reload() {
        entries = store.entries()
        // The entry being edited was deleted, here or on another device.
        if let id = editing?.id, !entries.contains(where: { $0.id == id }) { editing = nil }
    }

    private func show(_ message: String) {
        feedback = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if feedback == message { feedback = nil }
        }
    }
}

/// One entry's word, each way it is heard, and its priority, as the row's
/// Edit swipe opens it. `save` returns false when another entry already has
/// one of the pairs; the sheet then stays open and says so.
private struct DictionaryEntryEditor: View {
    let save: (String, [String], Bool) -> Bool
    @Environment(\.dismiss) private var dismiss
    @State private var term: String
    @State private var heardAs: [HeardForm]
    @State private var starred: Bool
    @State private var refused: String?
    @FocusState private var focused: UUID?

    private struct HeardForm: Identifiable {
        let id = UUID()
        var text: String
    }

    init(entry: DictionaryEntry, save: @escaping (String, [String], Bool) -> Bool) {
        self.save = save
        _term = State(initialValue: entry.term)
        _heardAs = State(initialValue: entry.heardAs.map { HeardForm(text: $0) })
        _starred = State(initialValue: entry.starred)
    }

    private var trimmed: String { term.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Write it as") {
                        TextField("Write it as", text: $term, prompt: Text("e.g. Kubernetes"))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    }
                }
                Section {
                    ForEach($heardAs) { $form in
                        TextField("Heard as", text: $form.text, prompt: Text("e.g. cooper netties"))
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                            .focused($focused, equals: form.id)
                    }
                    .onDelete { heardAs.remove(atOffsets: $0) }
                    Button("Add Heard As", systemImage: "plus") {
                        let form = HeardForm(text: "")
                        heardAs.append(form)
                        Task { @MainActor in focused = form.id }
                    }
                } header: { SettingsSectionHeader("Heard as") } footer: {
                    Text("Each way the speech model mishears it. Swipe left to remove one.")
                }
                Section {
                    Toggle("Prioritize", isOn: $starred)
                } footer: {
                    if let refused { Text(refused).foregroundStyle(.red) }
                }
            }
            .navigationTitle("Edit Word")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if save(trimmed, heardAs.map(\.text), starred) {
                            dismiss()
                        } else {
                            let heard = heardAs.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
                            refused = trimmed.count > 60 ? "Keep terms under 60 characters"
                                : heard ? "\(trimmed) is already heard that way" : "\(trimmed) is already in your dictionary"
                        }
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
        }
        // Full height: at half height Prioritize sat under the sheet's edge.
        .presentationDetents([.large])
    }
}

/// The CSV for `fileExporter`.
private struct CSVDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.commaSeparatedText] }
    let text: String

    init(text: String) { self.text = text }

    init(configuration: ReadConfiguration) throws {
        text = configuration.file.regularFileContents.map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
