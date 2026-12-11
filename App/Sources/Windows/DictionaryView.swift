import AppKit
import SwiftUI
import VoiceIQCore

/// The dictionary manager: teach it your words once, they're spelled right forever.
/// Terms ride in the cleanup prompt; explicit misspelling rules are enforced
/// deterministically after every dictation.
struct DictionaryView: View {
    /// Set by the menu bar's Add to Dictionary…; the pane puts the cursor in
    /// the add row and clears it.
    @Binding var addWordRequested: Bool
    private let store = DictionaryStore()

    @State private var entries: [DictionaryEntry] = []
    @State private var newTerm = ""
    @State private var newMisspelling = ""
    @State private var search = ""
    /// The entry open in the inline editor, with its edits so far.
    @State private var editing: Draft?
    @FocusState private var focusedField: AddField?
    @FocusState private var searchFocused: Bool
    private enum AddField: Hashable { case term, heardAs, editTerm, editHeardAs(UUID) }

    private struct Draft {
        let id: UUID
        var term: String
        var heardAs: [HeardForm]
        var starred: Bool

        init(_ entry: DictionaryEntry) {
            id = entry.id
            term = entry.term
            heardAs = entry.heardAs.map { HeardForm(text: $0) }
            starred = entry.starred
        }
    }

    private struct HeardForm: Identifiable {
        let id = UUID()
        var text: String
    }
    /// Transient feedback under the add row / in the footer ("Already in your
    /// dictionary", "Imported 12 words") — silence on a failed action reads as
    /// a broken button.
    @State private var feedback: String?
    @Environment(\.colorScheme) private var scheme
    private var grad: CGFloat { scheme == .dark ? 25 : 0 }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Dictionary", subtitle: "Names and terms VoiceiQ should always spell your way.")
            searchRow
            addRow
            if entries.isEmpty {
                emptyState
            } else {
                entryList
            }
            footer
        }
        .onAppear(perform: reload)
        .task(id: addWordRequested) {
            guard addWordRequested else { return }
            focusedField = .term
            addWordRequested = false
        }
        // Auto-learned words and entries synced from the iPhone arrive while
        // the pane is open.
        .onReceive(NotificationCenter.default.publisher(for: .gtDictionaryDidChange).receive(on: RunLoop.main)) { _ in reload() }
    }

    // Same field as History's header, so the two data panes share one header
    // shape and the window titlebar stays a plain title (a toolbar search field
    // restyled the titlebar and pushed the sidebar down on this pane only).
    private var searchRow: some View {
        HStack(spacing: VoiceIQUI.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(VQ.Colors.muted)
            TextField("Search your dictionary", text: $search)
                .focused($searchFocused)
                .textFieldStyle(.plain)
                .font(VoiceIQUI.TypeScale.body(grad: grad))
        }
        .searchCapsule(focused: searchFocused)
        .padding(.horizontal, VQ.Spacing.page)
    }

    /// The labels stay above the fields once they are filled in, so the right
    /// spelling and the misheard one can't be typed into each other's field
    /// (Hex labels its two columns for the same reason, anomalyco/hex, MIT).
    private var addRow: some View {
        HStack(alignment: .bottom, spacing: VoiceIQUI.Spacing.xs) {
            labeledField("Write it as", example: "e.g. Kubernetes", text: $newTerm, field: .term)
            labeledField("Heard as (optional)", example: "e.g. cooper netties", text: $newMisspelling, field: .heardAs)
            Button(action: add) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(VQ.Colors.accent)
                    .opacity(newTermIsEmpty ? 0.4 : 1)
            }
            .buttonStyle(.plain)
            .help("Add to your dictionary")
            .disabled(newTermIsEmpty)
        }
        .padding(.horizontal, VoiceIQUI.Spacing.m)
        .padding(.vertical, VoiceIQUI.Spacing.s)
        .background(RoundedRectangle(cornerRadius: VQ.Radius.card, style: .continuous).fill(VQ.Colors.surface))
        .overlay(RoundedRectangle(cornerRadius: VQ.Radius.card, style: .continuous).strokeBorder(VQ.Colors.hairline, lineWidth: 1))
        .padding(.horizontal, VQ.Spacing.page)
        .padding(.vertical, VoiceIQUI.Spacing.s)
    }

    private var newTermIsEmpty: Bool { newTerm.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func labeledField(_ label: String, example: String, text: Binding<String>, field: AddField) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
            TextField(example, text: text)
                .textFieldStyle(.plain)
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .focused($focusedField, equals: field)
                .onSubmit(add)
        }
    }

    private var filtered: [DictionaryEntry] {
        let base = entries.sorted {
            if $0.starred != $1.starred { return $0.starred }
            return $0.createdAt > $1.createdAt
        }
        let matching = search.isEmpty ? base : base.filter {
            $0.term.localizedCaseInsensitiveContains(search)
                || $0.heardAs.contains { $0.localizedCaseInsensitiveContains(search) }
        }
        return matching
    }

    private var entryList: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xl) {
                    section("Your words", filtered.filter { $0.source == .manual })
                    section("Learned from your corrections", filtered.filter { $0.source == .auto })
                }
                .padding(.horizontal, VQ.Spacing.page)
                .padding(.vertical, VoiceIQUI.Spacing.s)
            }
            // An editor low in the pane grows below the fold when it opens and
            // with each heard-as added: scroll just enough to show all of it.
            .onChange(of: editing?.id) { reveal(proxy) }
            .onChange(of: editing?.heardAs.count) { reveal(proxy) }
        }
    }

    /// After the editor has its new height.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard let id = editing?.id else { return }
        Task { @MainActor in
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id) }
        }
    }

    /// Cards fill the pane's width: as many 240 point columns as fit, two at
    /// the window's 880 point minimum and four or more in a wide window.
    private let columns = [GridItem(.adaptive(minimum: 240), spacing: VoiceIQUI.Spacing.s, alignment: .top)]

    @ViewBuilder
    private func section(_ title: String, _ items: [DictionaryEntry]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xs) {
                SectionCaption(text: "\(title) · \(items.count)")
                LazyVGrid(columns: columns, alignment: .leading, spacing: VoiceIQUI.Spacing.s) {
                    ForEach(items) { entry in
                        Group {
                            if editing?.id == entry.id { editor } else { entryCard(entry) }
                        }
                        .background(RoundedRectangle(cornerRadius: VQ.Radius.control, style: .continuous).fill(VQ.Colors.surface))
                        .overlay(RoundedRectangle(cornerRadius: VQ.Radius.control, style: .continuous).strokeBorder(VQ.Colors.hairline, lineWidth: 1))
                    }
                }
            }
        }
    }

    /// One word on a card: the spelling, what it is heard as, and
    /// "Prioritized" when it goes first in the list sent with each dictation.
    /// Every card reserves the heard-as lines, so cards in a row line up.
    private func entryCard(_ entry: DictionaryEntry) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: VoiceIQUI.Spacing.xs) {
                Text(entry.term)
                    .font(VoiceIQUI.TypeScale.bodyLarge(grad: grad))
                    .foregroundStyle(VQ.Colors.ink)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if entry.starred {
                    Text("Prioritized")
                        .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                        .foregroundStyle(VQ.Colors.accent)
                        .fixedSize()
                }
            }
            // A space, not "": an empty Text reserves no lines.
            Text(subtitle(entry) ?? " ")
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .foregroundStyle(VQ.Colors.muted)
                .lineLimit(2, reservesSpace: true)
        }
        .help([entry.term, subtitle(entry)].compactMap { $0 }.joined(separator: "\n"))
        .padding(.vertical, VoiceIQUI.Spacing.s)
        .padding(.leading, VoiceIQUI.Spacing.s)
        .rowActions { entryActions(entry) }
        // The strip right of the ⋯ is the card too.
        .padding(.trailing, VoiceIQUI.Spacing.xs)
        .contentShape(Rectangle())
        .contextMenu { entryActions(entry) }
    }

    @ViewBuilder
    private func entryActions(_ entry: DictionaryEntry) -> some View {
        Button("Edit…") {
            editing = Draft(entry)
            focus(.editTerm)
        }
        Button(entry.starred ? "Don't Prioritize" : "Prioritize") {
            store.toggleStar(id: entry.id)
            reload()
        }
        Divider()
        Button("Delete", role: .destructive) {
            store.remove(id: entry.id)
            reload()
        }
    }

    private func subtitle(_ entry: DictionaryEntry) -> String? {
        entry.heardAs.isEmpty ? nil : "heard as " + entry.heardAs.map { "“\($0)”" }.joined(separator: ", ")
    }

    /// The entry being edited, in its card's place: the word, each way it is
    /// heard (a field each, removable, with one more on request), and its
    /// priority. Return saves, Escape cancels. The controls take two lines so
    /// they fit the narrowest card.
    @ViewBuilder
    private var editor: some View {
        if let draft = editing {
            let canSave = !draft.term.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xs) {
                editorField("Write it as", example: "e.g. Kubernetes", text: binding(\.term, else: ""), field: .editTerm)
                ForEach(draft.heardAs) { form in
                    HStack(alignment: .bottom, spacing: VoiceIQUI.Spacing.xs) {
                        editorField(form.id == draft.heardAs.first?.id ? "Heard as" : "Also heard as",
                                    example: "e.g. cooper netties", text: heardAsBinding(form.id), field: .editHeardAs(form.id))
                        Button {
                            editing?.heardAs.removeAll { $0.id == form.id }
                        } label: {
                            Image(systemName: "minus.circle").foregroundStyle(VQ.Colors.muted)
                        }
                        .buttonStyle(.plain)
                        .help("Remove this heard-as")
                        .accessibilityLabel("Remove heard as \(form.text)")
                    }
                }
                Button {
                    let form = HeardForm(text: "")
                    editing?.heardAs.append(form)
                    focus(.editHeardAs(form.id))
                } label: {
                    Label("Add a heard-as", systemImage: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(VQ.Colors.accent)
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                HStack(spacing: VoiceIQUI.Spacing.s) {
                    Toggle("Prioritize", isOn: binding(\.starred, else: false))
                        .toggleStyle(.checkbox)
                    Spacer(minLength: 0)
                    Button("Cancel") { editing = nil }
                    Button("Save", action: saveEdit)
                        .buttonStyle(.borderedProminent)
                        .tint(VoiceIQUI.Colors.primaryFill)
                        .disabled(!canSave)
                }
                .font(VoiceIQUI.TypeScale.body(grad: grad))
            }
            .padding(VoiceIQUI.Spacing.s)
            .onExitCommand { editing = nil }
        }
    }

    private func editorField(_ label: String, example: String, text: Binding<String>, field: AddField) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
            TextField(example, text: text)
                .textFieldStyle(.roundedBorder)
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .focused($focusedField, equals: field)
                .onSubmit(saveEdit)
        }
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<Draft, Value>, else fallback: Value) -> Binding<Value> {
        Binding(get: { editing?[keyPath: keyPath] ?? fallback }, set: { editing?[keyPath: keyPath] = $0 })
    }

    /// After the field it names is on screen.
    private func focus(_ field: AddField) {
        Task { @MainActor in focusedField = field }
    }

    private func heardAsBinding(_ id: UUID) -> Binding<String> {
        Binding(
            get: { editing?.heardAs.first { $0.id == id }?.text ?? "" },
            set: { value in
                if let index = editing?.heardAs.firstIndex(where: { $0.id == id }) { editing?.heardAs[index].text = value }
            }
        )
    }

    private var emptyState: some View {
        Text("No words yet. Add a name or a term above, and it's spelled right in every dictation.")
            .font(VoiceIQUI.TypeScale.body(grad: grad))
            .foregroundStyle(VQ.Colors.muted)
            .padding(.horizontal, VQ.Spacing.page)
            .padding(.top, VoiceIQUI.Spacing.s)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.xs) {
            if DictionaryStore.prioritizingMatters(entries) {
                Text("Use a word's ⋯ menu to prioritize it. Each dictation uses up to \(DictionaryStore.vocabularyCap) of your words, prioritized ones first.")
                    .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                    .foregroundStyle(VQ.Colors.muted)
            }
            footerRow
        }
        .padding(.horizontal, VQ.Spacing.page)
        .padding(.vertical, VoiceIQUI.Spacing.s)
    }

    private var footerRow: some View {
        HStack {
            Text(feedback ?? "\(entries.count) \(entries.count == 1 ? "word" : "words")")
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(feedback == nil ? VQ.Colors.muted : VoiceIQUI.Colors.primary)
            Spacer()
            Button("Import CSV…", action: importCSV)
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(VQ.Colors.accent)
            Button("Export CSV…", action: exportCSV)
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(entries.isEmpty ? VQ.Colors.faint : VQ.Colors.accent)
                .disabled(entries.isEmpty)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func add() {
        let trimmed = newTerm.trimmingCharacters(in: .whitespacesAndNewlines)
        let heard = newMisspelling.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let existing = entries.first { $0.term.lowercased() == trimmed.lowercased() }
        guard store.add(term: trimmed, misspelling: heard.isEmpty ? nil : heard) else {
            showFeedback(trimmed.count > 60 ? "Keep terms under 60 characters"
                : heard.isEmpty ? "Already in your dictionary"
                : "\(existing?.term ?? trimmed) is already heard as “\(heard)”")
            return
        }
        if let existing { showFeedback("\(existing.term) is now also heard as “\(heard)”") }
        newTerm = ""
        newMisspelling = ""
        reload()
    }

    private func saveEdit() {
        guard let draft = editing else { return }
        let term = draft.term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        guard store.edit(id: draft.id, term: term, heardAs: draft.heardAs.map(\.text), starred: draft.starred) else {
            let heard = draft.heardAs.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            showFeedback(term.count > 60 ? "Keep terms under 60 characters"
                : heard ? "\(term) is already heard that way" : "\(term) is already in your dictionary")
            return
        }
        editing = nil
        reload()
    }

    private func reload() {
        entries = store.entries()
        // The entry being edited was deleted, here or on another device.
        if let id = editing?.id, !entries.contains(where: { $0.id == id }) { editing = nil }
    }

    private func showFeedback(_ message: String) {
        feedback = message
        Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            feedback = nil
        }
    }

    private func importCSV() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url,
              let csv = try? String(contentsOf: url, encoding: .utf8) else { return }
        let count = store.importCSV(csv)
        Log.ui.info("Dictionary: imported \(count) entries")
        reload()
        showFeedback(count == 0 ? "Nothing new to import" : "Imported \(count) \(count == 1 ? "word" : "words")")
    }

    private func exportCSV() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "voiceiq-dictionary.csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try store.exportCSV().write(to: url, atomically: true, encoding: .utf8)
            showFeedback("Exported \(entries.count) \(entries.count == 1 ? "word" : "words")")
        } catch {
            Log.ui.error("Dictionary export failed: \(error)")
            showFeedback("Export failed — couldn't write the file")
        }
    }
}
