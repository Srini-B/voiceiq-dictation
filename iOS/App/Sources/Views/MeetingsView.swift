import SwiftUI
import VoiceIQCore

private extension Notification.Name {
    static let meetingImportFinished = Notification.Name("io.blue.voiceiq.meeting-import-finished")
}

struct MeetingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var meetings: [MeetingMeta] = []
    @State private var fileAction: MeetingFileSheet.Action?
    @StateObject private var folders = MeetingFolderModel()
    /// The note a swipe is filing, in the folder sheet.
    @State private var filing: MeetingID?
    /// The note being renamed, and the title typed so far.
    @State private var renaming: MeetingMeta?
    @State private var titleDraft = ""
    /// The note a swipe is deleting, until the user confirms.
    @State private var deleting: MeetingMeta?
    @State private var search = ""
    /// Each note's words for the search, read off the main thread when a search
    /// starts: nil until then, when titles alone match. Folder names are matched
    /// separately, since they change without a reload.
    @State private var searchIndex: [MeetingID: String]?
    @State private var indexing: Task<Void, Never>?
    @StateObject private var cloud = CloudProviderSelection()
    @State private var hasKey = KeychainStore.hasModelKey
    @State private var addingKey = false

    var body: some View {
        ListDetailNavigation {
            List {
                // While searching, only the matches, as on Home; Stop stays in reach while recording.
                if search.isEmpty || recording {
                    NextMeetingSection()
                    if !hasKey {
                        Section {
                            NoKeyCard(name: cloud.provider.displayName) { addingKey = true }
                                .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.page,
                                                          bottom: 0, trailing: Theme.Spacing.page))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    }
                    Section {
                        RecorderCard(meetings: model.meetings)
                            .listRowInsets(EdgeInsets(top: Theme.Spacing.s, leading: Theme.Spacing.page,
                                                      bottom: Theme.Spacing.l, trailing: Theme.Spacing.page))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                }
                if !meetings.isEmpty {
                    if let folder = folders.filterFolder {
                        Text(folder.name)
                            .font(Theme.Fonts.caption())
                            .foregroundStyle(Theme.Colors.muted)
                            .noteRow(separator: false)
                    }
                    ForEach(sections) { section in
                        Section {
                            ForEach(section.meetings) { meta in
                                row(meta)
                            }
                        } header: {
                            Text(section.title)
                                .font(Theme.Fonts.caption())
                                .foregroundStyle(Theme.Colors.muted)
                                .textCase(nil)
                                .listRowInsets(EdgeInsets(top: Theme.Spacing.l, leading: Theme.Spacing.page, bottom: Theme.Spacing.s, trailing: Theme.Spacing.page))
                                // A pinned header covers the rows scrolling under it, as on Home.
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background {
                                    Theme.Colors.canvas
                                        .padding(EdgeInsets(top: -Theme.Spacing.l, leading: -Theme.Spacing.page, bottom: -Theme.Spacing.s, trailing: -Theme.Spacing.page))
                                }
                        }
                    }
                    if shown.isEmpty && search.isEmpty {
                        Text("No notes in this folder")
                            .font(Theme.Fonts.callout())
                            .foregroundStyle(Theme.Colors.muted)
                            .noteRow(separator: false)
                    }
                }
                // Only once the notes are read: until then titles alone match.
                if shown.isEmpty && !search.isEmpty && searchIndex != nil {
                    Text("No notes match “\(search)”.")
                        .font(Theme.Fonts.callout())
                        .foregroundStyle(Theme.Colors.muted)
                        .noteRow(separator: false)
                }
            }
            // A plain hairline list on the canvas, as Home (docs/design/redesign-2026-11.md).
            .listStyle(.plain)
            .themedBackground()
            .modifier(HardTopEdge())
            // An opaque bar keeps scrolled notes out from under the title. With
            // it iOS 26 drops the large title, so the title is inline, as on
            // Home, whose always-visible search keeps it inline too.
            .toolbarBackground(Theme.Colors.canvas, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .keyboardDismissable()
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search notes")
            .onChange(of: search) { old, new in
                // Starting a search reads the notes afresh (a local rename doesn't
                // reload the list); ending one drops what it read.
                if old.isEmpty != new.isEmpty { reload() }
            }
            .navigationTitle("Notes")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Also with no notes, as on the Mac: folders outlive their notes.
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        MeetingFolderFilterItems(model: folders, allTitle: "All notes")
                    } label: {
                        Label("Folders", systemImage: folders.filter == nil ? "folder" : "folder.fill")
                    }
                    .tint(Theme.Colors.inkSecondary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button("Import", systemImage: "square.and.arrow.down") { fileAction = .importFiles }
                        Button("Export", systemImage: "square.and.arrow.up") { fileAction = .exportCSV }
                            .disabled(meetings.isEmpty)
                    } label: { Image(systemName: "ellipsis.circle") }
                    .accessibilityLabel("Import or export meetings")
                    .tint(Theme.Colors.inkSecondary)
                }
            }
            .sheet(item: $fileAction) { action in
                MeetingFileSheet(action, store: model.meetings.store) {
                    reload()
                    NotificationCenter.default.post(name: .meetingImportFinished, object: nil)
                }
            }
            // A tab never shown yet is built at launch, but hears no change until
            // it first appears, so a key added before that left the card up.
            .onAppear { hasKey = KeychainStore.hasModelKey; reload() }
            .onReceive(model.meetings.$phase) { _ in reload() }
            .onReceive(model.meetings.$processing) { _ in reload() }
            .onReceive(NotificationCenter.default.publisher(for: .gtMeetingsDidChange).receive(on: RunLoop.main)) { note in
                // While searching, local changes too, such as a speaker renamed in the iPad's detail pane.
                if note.object as? String == "sync" || !search.isEmpty { reload() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
                if KeychainStore.affectsModelKey(note.object) { hasKey = KeychainStore.hasModelKey }
            }
            .sheet(isPresented: $addingKey) {
                NavigationStack {
                    KeysView().toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { addingKey = false } }
                    }
                }
                // The root's alert can't show over this sheet.
                .cellularDownloadAlert(inSheet: true)
            }
        } placeholder: {
            DetailPlaceholder(systemImage: "doc.text", title: "No note selected")
        }
        .meetingFolderEditing(folders, noun: "notes")
        .alert("Rename Note", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Title", text: $titleDraft)
            Button("Cancel", role: .cancel) {}
            Button("Rename", action: rename)
        } message: {
            Text("Leave it empty to use the title from the notes.")
        }
        // An alert, not a confirmation dialog: on iOS 27 the dialog drew as a
        // popover with no background over the rows (see Discard below).
        .alert("Delete this note?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { meta in
            Button("Delete", role: .destructive) { delete([meta]) }
            Button("Cancel", role: .cancel) {}
        } message: { meta in
            // An import has no audio.
            Text("“\(rowTitle(meta))” and its transcript\(meta.importedFrom == nil ? " and audio" : "") are deleted.")
        }
        .sheet(isPresented: Binding(get: { filing != nil }, set: { if !$0 { filing = nil } })) {
            if let filing {
                MeetingFolderPicker(model: folders, meeting: filing) { self.filing = nil }
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private var recording: Bool {
        if case .recording = model.meetings.phase { return true }
        return false
    }

    /// The folder's notes, or the ones matching the search.
    private var shown: [MeetingMeta] {
        let filed = folders.shown(meetings)
        guard !search.isEmpty else { return filed }
        // Folder names are read live: filing a note doesn't reload the list.
        return filed.filter { meta in
            (searchIndex?[meta.id] ?? rowTitle(meta)).localizedStandardContains(search)
                || folders.names(of: meta.id).contains { $0.localizedStandardContains(search) }
        }
    }

    /// Reads every note's words off the main thread while searching; the last
    /// index stays in use until the new one arrives.
    private func indexForSearch() {
        indexing?.cancel()
        guard !search.isEmpty else { searchIndex = nil; return }
        let metas = meetings, store = model.meetings.store
        indexing = Task {
            let reading = Task.detached(priority: .userInitiated) { Self.searchWords(metas, notes: store.allNotes()) }
            // Cancelling this task cancels the read too, which stops between notes.
            let index = await withTaskCancellationHandler { await reading.value } onCancel: { reading.cancel() }
            guard !Task.isCancelled, !search.isEmpty else { return }
            searchIndex = index
        }
    }

    nonisolated private static func searchWords(_ metas: [MeetingMeta], notes all: [MeetingID: MeetingNotes]) -> [MeetingID: String] {
        Dictionary(uniqueKeysWithValues: metas.map { meta in
            let notes = all[meta.id]
            // The row's own words, then everyone the people line can name:
            // typed, suggested and seen on screen.
            var words = [rowTitle(meta), rowSource(meta) ?? ""] + meta.knownNames(notes)
            if let notes {
                words += [notes.summary] + notes.decisions + notes.notes
                words += notes.actions.flatMap { [$0.text, $0.owner ?? "", $0.deadline ?? ""] }
                words += (notes.sections ?? []).flatMap { [$0.title] + $0.items }
            }
            return (meta.id, words.joined(separator: "\n"))
        })
    }

    private func row(_ meta: MeetingMeta) -> some View {
        MeetingRow(meta: meta, folders: folders.names(of: meta.id))
            // A hidden link, so the list adds no chevron (as Home). The id
            // gives each note its own detail state in the split view.
            .background {
                NavigationLink("") { MeetingDetail(meta: meta, folders: folders, reloadList: reload).id(meta.id) }
                    .opacity(0)
            }
            // Every row action is a swipe (as Home and Dictionary): the note's
            // own actions on the leading edge, Delete on the trailing one.
            .swipeActions(edge: .leading) {
                Button("Folders", systemImage: "folder") { filing = meta.id }.tint(Theme.Colors.swipeAccent)
                // A redo running now would write over the new title.
                if !model.meetings.isBusy(meta.id) {
                    Button("Rename", systemImage: "pencil") { titleDraft = rowTitle(meta); renaming = meta }
                        .tint(Theme.Colors.swipeNeutral)
                }
            }
            // Not onDelete: Apple documents that a custom swipe takes away its swipe
            // (iOS 27.0 still offered it, but nothing promises that).
            // Deleting mid-transcription would leave its AssemblyAI calls running
            // with nowhere to save (the Mac's More menu is disabled the same way).
            // It asks first, as the Mac does: deleting removes the only copy
            // of the audio, so no full swipe deletes on its own.
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                if !model.meetings.isBusy(meta.id) {
                    // Red, as the app's accent tint would otherwise turn it blue.
                    Button("Delete", systemImage: "trash") { deleting = meta }.tint(.red)
                }
            }
            .noteRow()
    }

    private var sections: [NoteDaySection] { NoteDaySection.group(shown) }

    private func delete(_ notes: [MeetingMeta]) {
        for meta in notes where !model.meetings.isBusy(meta.id) {
            try? model.meetings.store.delete(id: meta.id)
        }
        reload()
    }

    private func rename() {
        guard let meta = renaming, titleDraft.trimmingCharacters(in: .whitespacesAndNewlines) != rowTitle(meta) else { return }
        try? model.meetings.store.renameMeeting(id: meta.id, title: titleDraft)
        reload()
    }

    private func reload() {
        meetings = model.meetings.store.list().sorted { $0.startedAt > $1.startedAt }
        folders.reload(meetings)
        indexForSearch()
    }
}

extension WaveformStyle {
    /// The iPhone's meeting waveform type: caption for the legend, meta with tabular figures for times.
    static let theme = WaveformStyle(label: Theme.Fonts.caption(),
                                     time: Theme.Fonts.footnote().monospacedDigit())
}

/// The title a note's row shows.
private func rowTitle(_ meta: MeetingMeta) -> String {
    meta.displayTitle() ?? "New note"
}

/// Where a note came from, in its row's meta line: the import's app, or the call's app or site.
private func rowSource(_ meta: MeetingMeta) -> String? {
    if let app = meta.importedFrom { return app }
    switch meta.source {
    case .app(_, let name)?: return name
    case .browser(_, let host)?: return host
    case nil: return nil
    }
}

/// Notes grouped by the day they started, newest first, as Home groups dictations.
private struct NoteDaySection: Identifiable {
    let day: Date
    let meetings: [MeetingMeta]
    var id: Date { day }

    var title: String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return "Today" }
        if calendar.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    /// Keeps the order of `meetings` within each day.
    static func group(_ meetings: [MeetingMeta]) -> [NoteDaySection] {
        let grouped = Dictionary(grouping: meetings) { Calendar.current.startOfDay(for: $0.startedAt) }
        return grouped.keys.sorted(by: >).map { NoteDaySection(day: $0, meetings: grouped[$0] ?? []) }
    }
}

private extension View {
    /// A row on the canvas at the page margin, with a hairline between rows, as on Home.
    func noteRow(separator: Bool = true) -> some View {
        listRowBackground(Theme.Colors.canvas)
            .listRowInsets(EdgeInsets(top: 0, leading: Theme.Spacing.page, bottom: 0, trailing: Theme.Spacing.page))
            .listRowSeparator(separator ? .visible : .hidden)
            .listRowSeparatorTint(Theme.Colors.hairline)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

private struct RecorderCard: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var meetings: MeetingEngine
    @State private var pulse = false
    @State private var confirmingDiscard = false

    var body: some View {
        Group {
            switch meetings.phase {
            // On the canvas, not in a card, idle or recording: cards are for
            // Settings (docs/design/redesign-2026-11.md).
            case .recording: recording(since: meetings.timerStart).padding(.top, Theme.Spacing.xl).padding(.bottom, Theme.Spacing.l)
            default: idle.padding(.vertical, Theme.Spacing.xl)
            }
        }
        // An alert, not a confirmation dialog: on iOS 27 the dialog drew as a
        // popover with no background over the Past notes rows.
        .alert("Discard this recording?", isPresented: $confirmingDiscard) {
            Button("Discard", role: .destructive) { meetings.discardRecording() }
            Button("Keep recording", role: .cancel) {}
        } message: {
            Text("Its audio is deleted and no notes are made.")
        }
        // A recording that stops on its own never leaves its Discard question up.
        .onChange(of: meetings.phase) { _, phase in
            if case .recording = phase {} else { confirmingDiscard = false }
        }
    }

    private var idle: some View {
        VStack(spacing: Theme.Spacing.m) {
            // Brand blue until it records: red means recording only.
            TalkKey(recording: false, action: model.startMeeting)
            Text("Record notes").font(Theme.Fonts.headline()).foregroundStyle(Theme.Colors.ink)
            Text("Records the room with your \(UIDevice.current.localizedModel)'s mic.")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
    }

    private func recording(since: Date) -> some View {
        VStack(spacing: Theme.Spacing.l) {
            HStack(spacing: Theme.Spacing.s) {
                if meetings.isPaused {
                    Label("Paused", systemImage: "pause.fill").font(Theme.Fonts.label())
                } else {
                    Circle()
                        .fill(Theme.Colors.recording)
                        .frame(width: 10, height: 10)
                        .opacity(pulse ? 0.35 : 1)
                        .scaleEffect(pulse ? 0.8 : 1)
                        .onAppear {
                            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
                        }
                        .onDisappear { pulse = false }
                    Text("Recording").font(Theme.Fonts.label()).foregroundStyle(Theme.Colors.recording)
                }
            }
            Group {
                if let pausedAt = meetings.pausedAt {
                    Text(MeetingPlaybackBar.clock(pausedAt.timeIntervalSince(since)))
                } else {
                    Text(timerInterval: since...Date.distantFuture, countsDown: false)
                }
            }
            .font(Theme.Fonts.numeric(48, weight: 250))
            .foregroundStyle(Theme.Colors.ink)
            LiveMeetingWaveform(engine: meetings, style: .theme, hearsCall: false)
            HStack(spacing: Theme.Spacing.l) {
                Button {
                    meetings.setPaused(!meetings.isPaused)
                } label: {
                    Label(meetings.isPaused ? "Resume" : "Pause", systemImage: meetings.isPaused ? "play.fill" : "pause.fill")
                        .font(Theme.Fonts.label())
                        .frame(minHeight: 44)
                }
                .buttonStyle(.borderless)
                Button(action: model.stopMeeting) {
                    Label("Stop", systemImage: "stop.fill")
                        .font(Theme.Fonts.label())
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, Theme.Spacing.l)
                        .frame(minHeight: 44)
                        .background(Capsule().fill(VQ.Colors.recordFill))
                }
                .buttonStyle(.plain)
            }
            // Borderless: in a List row, a default-style button takes every tap on the card.
            Button("Discard", role: .destructive) { confirmingDiscard = true }
                .buttonStyle(.borderless)
                .font(Theme.Fonts.label())
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity)
    }
}

private struct MeetingRow: View {
    @EnvironmentObject private var session: VoiceSession
    let meta: MeetingMeta
    let folders: [String]
    /// `.increased` while the row is selected in the iPad split view.
    @Environment(\.backgroundProminence) private var prominence

    var body: some View {
        let selected = prominence == .increased
        VStack(alignment: .leading, spacing: 6) {
            // Centred, so a status beside a tall row sits level with it.
            HStack(alignment: .center, spacing: Theme.Spacing.m) {
                // As a Home row: the meta line, then the title.
                VStack(alignment: .leading, spacing: 6) {
                    Text(metaLine)
                        .font(Theme.Fonts.footnote())
                        .foregroundStyle(selected ? Theme.Colors.onAccent.opacity(0.8) : Theme.Colors.muted)
                    Text(rowTitle(meta))
                        .font(Theme.Fonts.headline())
                        .foregroundStyle(selected ? Theme.Colors.onAccent : Theme.Colors.ink)
                        .lineLimit(2)
                    if !folders.isEmpty {
                        // Text, not a Label: a list row gives a Label's icon a column of its own.
                        Text("\(Image(systemName: "folder")) \(folders.joined(separator: ", "))")
                            .font(Theme.Fonts.caption())
                            .foregroundStyle(selected ? Theme.Colors.onAccent.opacity(0.8) : Theme.Colors.muted)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                status
            }
            // The length under the text, as on a Home row. An import has no
            // length to show (Granola's export has none).
            if meta.importedFrom == nil, meta.durationSeconds >= 1 {
                DurationChip(seconds: meta.durationSeconds).padding(.top, 2)
            }
        }
        .padding(.vertical, 14)
    }

    @ViewBuilder private var status: some View {
        switch meta.status {
        case .done: EmptyView()
        // The note being recorded now, as the Mac's list marks it; not "Processing".
        case .recording:
            let paused = session.meetingPausedAt != nil
            Label(paused ? "Paused" : "Recording", systemImage: paused ? "pause.fill" : "circle.fill")
                .labelStyle(.titleAndIcon)
                .font(Theme.Fonts.caption())
                .foregroundStyle(prominence == .increased ? Theme.Colors.onAccent : Theme.Colors.recording)
                .imageScale(.small)
        case .failed where meta.waitsForService != nil: StatusChip(text: "Waiting", tone: .pending)
        case .failed:
            // Not record red: red means recording only.
            Text("Failed")
                .font(Theme.Fonts.caption())
                .foregroundStyle(Theme.Colors.pending)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Theme.Colors.pending.opacity(0.12)))
        default: StatusChip(text: "Processing", tone: .pending)
        }
    }

    /// The time (the day is the section's header), then where the note came from.
    private var metaLine: String {
        [meta.timeText, rowSource(meta)].compactMap { $0 }.joined(separator: " · ")
    }
}

private struct MeetingDetail: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    /// Deleted while open, on another device or from the list beside it (iPad).
    @State private var gone = false
    /// The large title has scrolled under the bar, which then shows it instead.
    @State private var titleHidden = false
    @State private var confirmingSplit = false
    /// Rename… and Delete… from the More menu, as a row's swipes offer them.
    @State private var renaming = false
    @State private var titleDraft = ""
    @State private var confirmingDelete = false
    /// The page title's bottom in the scroll content.
    @State private var titleBottom: CGFloat = .infinity
    @State private var meta: MeetingMeta
    @State private var notes: MeetingNotes?
    @State private var transcript: [TranscriptSegment] = []
    /// Markdown files to share, one per export choice.
    @State private var exports: [(label: String, url: URL)] = []
    /// The speaker whose name is being chosen.
    @State private var naming: String?
    /// The transcript line in the edit sheet.
    @State private var editing: TranscriptSegment?
    /// What the note is doing in the background; nil when idle.
    @State private var step: MeetingStatus?
    @ObservedObject var folders: MeetingFolderModel

    /// The list beside it (iPad) skips local changes while not searching.
    let reloadList: () -> Void

    init(meta: MeetingMeta, folders: MeetingFolderModel, reloadList: @escaping () -> Void) {
        _meta = State(initialValue: meta)
        self.folders = folders
        self.reloadList = reloadList
    }

    /// Nothing to play while the note is still recording.
    private var audio: RecordedAudio {
        .meeting(folder: meta.status == .recording ? nil : model.meetings.store.folder(for: meta.id),
                 name: meta.displayTitle(notes: notes) ?? "Notes")
    }

    /// Nil until the note has a transcript to ask about.
    private var chat: MeetingChatModel? {
        transcript.isEmpty ? nil : MeetingChatModel.shared(meta.id, store: model.meetings.store)
    }

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
                    if gone {
                        Card { Text("This note was deleted.").font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.muted) }
                    }
                    let filedIn = folders.names(of: meta.id)
                    if !filedIn.isEmpty && !gone {
                        Label(filedIn.joined(separator: ", "), systemImage: "folder")
                            .font(Theme.Fonts.footnote())
                            .foregroundStyle(Theme.Colors.muted)
                    }
                    if let step { processingCard(step) }
                    // Above the notes too: a failed redo keeps the old notes (Neon).
                    // Not during a Retry: its spinner replaces the old error.
                    if step == nil, let failure { failureCard(failure) }
                    if meta.speakersUnsplit == true, meta.status == .done, step == nil, !gone {
                        Card {
                            Text("The speaker model failed on this note, so some people may be shown as one speaker.")
                                .font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.muted)
                            // A synced note has no recording to split; sync never carries audio (Neon on #133).
                            if audio.isAvailable {
                                Button("Split speakers again") { confirmingSplit = true }.buttonStyle(.primaryPill)
                                    .alert("Split speakers again?", isPresented: $confirmingSplit) {
                                        Button("Split") { model.meetings.retry(id: meta.id) }
                                        Button("Cancel", role: .cancel) {}
                                    } message: {
                                        Text("The notes are written again, and edits to the transcript are replaced.")
                                    }
                            } else {
                                Text("Open this note on the Mac that recorded it to split speakers again.")
                                    .font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.muted)
                            }
                        }
                    }
                    if let notes { notesContent(notes) }
                    else if failure == nil && step == nil && !gone { processingCard(.summarizing) }
                    if let chat { MeetingChatTurns(chat: chat, scroller: scroller) }
                    if !gone {
                        section("Audio") {
                            // The waveform bar from the playback work, on the page instead of a card.
                            RecordingAudioControls(audio: audio)
                        }
                    }
                    if !transcript.isEmpty { transcriptContent }
                }
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.vertical, Theme.Spacing.l)
                .readableWidth()
                .coordinateSpace(.named("note"))
            }
            // Measured in the content, so the bar's height on each device or window doesn't matter (Neon).
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top >= titleBottom } action: { _, past in
                titleHidden = past
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let chat { MeetingChatInput(chat: chat, noun: notes?.type.flatMap(MeetingKind.init(rawValue:)) == nil ? "note" : "meeting") }
        }
        .themedBackground()
        // Not twice: the bar shows the title only once the page's own has scrolled away (Fable, M6).
        .navigationTitle(notes == nil || titleHidden ? meta.displayTitle(notes: notes) ?? "New note" : "")
        .navigationBarTitleDisplayMode(.inline)
        // The title has the bar to itself; folders, redo and export are one menu (Fable, M6).
        .toolbar {
            if !gone || !exports.isEmpty {
                Menu {
                    if !gone {
                        Menu {
                            MeetingFolderToggles(model: folders, meeting: meta.id)
                        } label: {
                            Label("Folders", systemImage: folders.names(of: meta.id).isEmpty ? "folder" : "folder.fill")
                        }
                    }
                    if failure != nil && !gone {
                        Button { model.meetings.retry(id: meta.id) } label: { Label("Retry", systemImage: "arrow.clockwise") }
                            .disabled(model.meetings.isBusy(meta.id))
                    } else if meta.status == .done && !gone {
                        Menu {
                            Button("Notes") { model.meetings.regenerateNotes(id: meta.id) }.disabled(transcript.isEmpty)
                            Button("Transcript and notes") { model.meetings.retry(id: meta.id, fresh: true) }
                                .disabled(!audio.isAvailable)
                        } label: { Label("Redo", systemImage: "arrow.clockwise") }
                            .disabled(model.meetings.isBusy(meta.id))
                    }
                    if !exports.isEmpty {
                        Menu {
                            ForEach(exports, id: \.label) { export in ShareLink(export.label, item: export.url) }
                        } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    }
                    if !gone {
                        Button("Rename…", systemImage: "pencil") { titleDraft = rowTitle(meta); renaming = true }
                            .disabled(model.meetings.isBusy(meta.id))
                        Divider()
                        Button("Delete…", systemImage: "trash", role: .destructive) { confirmingDelete = true }
                            .disabled(model.meetings.isBusy(meta.id))
                            // The menu's ink2 tint would grey its icon; the system red, as its title.
                            .tint(.red)
                    }
                } label: { Label("More", systemImage: "ellipsis") }
                .tint(Theme.Colors.inkSecondary)
            }
        }
        .alert("Rename Note", isPresented: $renaming) {
            TextField("Title", text: $titleDraft)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                guard !model.meetings.isBusy(meta.id), titleDraft.trimmingCharacters(in: .whitespacesAndNewlines) != rowTitle(meta) else { return }
                try? model.meetings.store.renameMeeting(id: meta.id, title: titleDraft)
                load()
                reloadList()
            }
        } message: {
            Text("Leave it empty to use the title from the notes.")
        }
        .alert("Delete this note?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) {
                guard !model.meetings.isBusy(meta.id) else { return }
                try? model.meetings.store.delete(id: meta.id)
                reloadList()
                load()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("“\(rowTitle(meta))” and its transcript\(meta.importedFrom == nil ? " and audio" : "") are deleted.")
        }
        // Text scrolled under the bar no longer shows through beside the title.
        .toolbarBackground(Theme.Colors.canvas, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .modifier(HardTopEdge())
        .sheet(isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } })) {
            if let speaker = naming { speakerNames(speaker) }
        }
        .sheet(item: $editing) { segment in
            TranscriptLineEditor(segment: segment, speaker: meta.displayName(segment.speaker, notes: notes)) { text in
                try? model.meetings.store.editTranscriptSegment(segment.id, text: text, meeting: meta.id)
                load()
            }
        }
        .onAppear(perform: load)
        // The iPad sidebar can update the open note. Rebuild its share files once per batch.
        .onReceive(NotificationCenter.default.publisher(for: .meetingImportFinished)) { _ in load() }
        .onReceive(model.meetings.$processing) { busy in
            step = busy[meta.id]
            if step == nil { load() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtMeetingsDidChange).receive(on: RunLoop.main)) { note in
            // A delete from the list too, so iPad's open note closes instead of staying on screen.
            let changed = note.object as? String == "sync" || note.userInfo?[MeetingStore.deletedFromCloudKey] as? Bool == true
            if changed, note.userInfo?[MeetingStore.idKey] as? String == meta.id.uuid.uuidString { load() }
        }
    }

    @ViewBuilder private func notesContent(_ notes: MeetingNotes) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
            Text(meta.displayTitle(notes: notes) ?? notes.title).font(Theme.Fonts.title()).foregroundStyle(Theme.Colors.ink)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("note")).maxY } action: { titleBottom = $0 }
            // The kind sits on the date line, so the title has the full width.
            HStack(spacing: Theme.Spacing.s) {
                Text(meta.whenText).font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.muted)
                if let kind = notes.type.flatMap(MeetingKind.init(rawValue:)) {
                    StatusChip(text: kind.displayName, tone: .off)
                }
            }
            if !speakers.isEmpty { people }
        }
        section("Summary") { Text(notes.summary).font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.ink) }
        ForEach(Array((notes.sections ?? []).enumerated()), id: \.offset) { _, section in
            if !section.items.isEmpty { bulletGroup(section.title, items: section.items) }
        }
        if !notes.decisions.isEmpty { bulletGroup("Decisions", items: notes.decisions) }
        if !notes.actions.isEmpty { actionItems(notes.actions) }
        if !notes.notes.isEmpty { bulletGroup("Notes", items: notes.notes) }
    }

    /// The note owner first, then the others; an import without speaker labels has none.
    private var speakers: [String] {
        let others = MeetingSpeaker.others(in: transcript).filter { $0 != GranolaImport.unlabeledSpeaker }
        return (transcript.contains { $0.speaker == MeetingSpeaker.you } ? [MeetingSpeaker.you] : []) + others
    }

    /// Everyone heard, in plain muted text; their colours stay in the transcript.
    private var people: some View {
        let names = speakers.map { meta.displayName($0, notes: notes) }
        return Text(names.joined(separator: ", "))
            .font(Theme.Fonts.footnote())
            .foregroundStyle(Theme.Colors.muted)
            .accessibilityLabel("With " + names.joined(separator: ", "))
    }

    private func bulletGroup(_ title: String, items: [String]) -> some View {
        section(title) {
            VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                    HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                        Text("•").foregroundStyle(Theme.Colors.accent)
                        Text(item).font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.ink)
                    }
                }
            }
        }
    }

    private func actionItems(_ actions: [ActionItem]) -> some View {
        section("Action items") {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
                            Image(systemName: "circle").foregroundStyle(Theme.Colors.muted)
                            Text(action.owner.map { "\($0): " } ?? "").font(Theme.Fonts.body().weight(.semibold))
                                + Text(action.text).font(Theme.Fonts.body())
                        }
                        .foregroundStyle(Theme.Colors.ink)
                        if let deadline = action.deadline {
                            Text(deadline).font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.muted)
                                .padding(.leading, 28)
                        }
                    }
                }
            }
        }
    }

    private var transcriptContent: some View {
        section("Transcript") {
            VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                let others = MeetingSpeaker.others(in: transcript)
                ForEach(MeetingSpeaker.turns(in: transcript)) { turn in
                    VStack(alignment: .leading, spacing: Theme.Spacing.xs) {
                        HStack(spacing: Theme.Spacing.s) {
                            speakerMenu(turn.speaker)
                            if let start = turn.start {
                                Text(MeetingNotesPrompt.clock(start)).font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.muted)
                            }
                        }
                        ForEach(Array(turn.lines.enumerated()), id: \.element.id) { index, line in
                            let resumes = turn.resumes(at: index)
                            lineText(line, speaker: turn.speaker, resumes: resumes, others: others)
                                // A spoken pause after the name VoiceOver reads before the words.
                                .accessibilityLabel(line.aside || resumes
                                    ? "\(meta.displayName(line.aside ? line.segment.speaker : turn.speaker, notes: notes)): \(line.segment.text)"
                                    : line.segment.text)
                                .padding(.leading, line.aside ? 12 : 0)
                                .padding(.vertical, line.aside ? 3 : 0)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                                .contextMenu {
                                    // A redo running now would write over the change.
                                    if !model.meetings.isBusy(meta.id) && !gone {
                                        // An aside has no heading to tap; its speaker is named from here.
                                        if line.aside {
                                            Button("Name \(meta.displayName(line.segment.speaker, notes: notes))…", systemImage: "person.crop.circle") {
                                                naming = line.segment.speaker
                                            }
                                        }
                                        Button("Edit", systemImage: "pencil") { editing = line.segment }
                                        Button("Delete", systemImage: "trash", role: .destructive) {
                                            try? model.meetings.store.deleteTranscriptSegment(line.segment.id, meeting: meta.id)
                                            load()
                                        }
                                    }
                                }
                        }
                    }
                }
            }
        }
    }

    /// A caption over hairline content, with no card around it, as on a dictation's page.
    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(title)
                .font(Theme.Fonts.caption())
                .foregroundStyle(Theme.Colors.muted)
            Divider().overlay(Theme.Colors.hairline)
            // 16 on a 24 line, as the spec says; the font's own line is 20.
            content().lineSpacing(4)
        }
    }

    /// A line of the turn. Someone else's short reply shows under a small muted
    /// name, unlike a heading; the run's speaker is named again where they go on after it.
    private func lineText(_ line: TranscriptTurn.Line, speaker: String, resumes: Bool, others: [String]) -> Text {
        if line.aside {
            // An em space parts the name from the words, as on the Mac.
            return Text(meta.displayName(line.segment.speaker, notes: notes) + "\u{2003}")
                .font(Theme.Fonts.caption()).foregroundColor(Theme.Colors.muted)
                + Text(line.segment.text).font(Theme.Fonts.body()).foregroundColor(Theme.Colors.muted)
        }
        let words = Text(line.segment.text).font(Theme.Fonts.body()).foregroundColor(Theme.Colors.ink)
        guard resumes else { return words }
        let hex = MeetingSpeaker.colorHex(speaker, others: others)
        return Text(meta.displayName(speaker, notes: notes) + "  ")
            .font(Theme.Fonts.label()).foregroundColor(Theme.Colors.dynamic(light: hex.light, dark: hex.dark))
            + words
    }

    /// The speaker's name in their colour; tapping it offers the names this
    /// note knows, under a search field that also takes a new name.
    private func speakerMenu(_ speaker: String) -> some View {
        let hex = MeetingSpeaker.colorHex(speaker, others: MeetingSpeaker.others(in: transcript))
        let name = meta.displayName(speaker, notes: notes)
        return Button { naming = speaker } label: {
            HStack(spacing: 3) {
                Text(name).font(Theme.Fonts.label())
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .foregroundStyle(Theme.Colors.dynamic(light: hex.light, dark: hex.dark))
        }
    }

    private func speakerNames(_ speaker: String) -> some View {
        let pick: (String) -> Void = { rename(speaker, $0); naming = nil }
        // A guess until confirmed: choosing it types it, which also teaches the voice.
        let note = meta.unconfirmed(speaker, notes: notes).map { suggested in
            "Suggested" + (suggested.evidence.map { ": \($0)" } ?? "") + ". Choose \(suggested.name ?? "it") to confirm it, or type another name above."
        }
        // Only a typed name is ticked: a suggestion waits to be chosen.
        return SearchableListSheet(title: "Speaker name", options: meta.knownNames(notes).map { SearchOption(value: $0, name: $0) },
                                   isSelected: { $0 == meta.speakerNames[speaker] }, prompt: "Search or type a name", other: pick,
                                   reset: (meta.speakerNames[speaker] ?? "").isEmpty ? nil : { pick("") }, note: note, choose: pick)
    }

    private func rename(_ speaker: String, _ name: String) {
        try? model.meetings.store.renameSpeaker(id: meta.id, label: speaker, name: name)
        load()
    }

    private var failure: String? {
        if case .failed(let reason) = meta.status { reason } else { nil }
    }

    private func failureCard(_ reason: String) -> some View {
        Card {
            Text(reason).font(Theme.Fonts.body()).foregroundStyle(Theme.Colors.muted)
            Button("Retry") { model.meetings.retry(id: meta.id) }.buttonStyle(.primaryPill)
        }
    }

    private func processingCard(_ step: MeetingStatus) -> some View {
        Card {
            HStack(spacing: Theme.Spacing.m) {
                ProgressView().tint(Theme.Colors.accent)
                Text(step == .transcribing ? "Transcribing" : "Writing notes").font(Theme.Fonts.headline()).foregroundStyle(Theme.Colors.ink)
            }
        }
    }

    private func load() {
        let store = model.meetings.store
        guard let current = store.list().first(where: { $0.id == meta.id }) else {
            gone = true; notes = nil; transcript = []; exports = []
            dismiss()
            return
        }
        meta = current
        notes = try? store.loadNotes(id: meta.id)
        transcript = (try? store.loadTranscript(id: meta.id)) ?? []
        // Shared as files so "Save to Files" keeps a .md named after the note.
        let title = (meta.displayTitle(notes: notes) ?? "Notes").replacingOccurrences(of: "/", with: "-")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(meta.id.uuid.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var choices: [(String, String, MeetingStore.ExportParts)] = []
        if notes != nil { choices.append(("Notes", " notes", .notes)) }
        if !transcript.isEmpty { choices.append(("Transcript", " transcript", .transcript)) }
        if notes != nil, !transcript.isEmpty { choices.append(("Notes and transcript", "", .both)) }
        exports = choices.compactMap { label, suffix, parts in
            let url = folder.appendingPathComponent(title + suffix + ".md")
            guard let text = try? store.markdown(id: meta.id, parts: parts),
                  (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
            return (label, url)
        }
    }
}

/// iOS 26 fades scrolled text under a glass bar instead of drawing the bar's
/// background; a hard edge keeps it out from under the title.
struct HardTopEdge: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) { content.scrollEdgeEffectStyle(.hard, for: .top) } else { content }
    }
}

/// Without a key for the chosen provider: what Notes need, plainly, and where to add it.
private struct NoKeyCard: View {
    let name: String
    let addKey: () -> Void

    var body: some View {
        Card {
            Text("Notes use your own \(name) account")
                .font(Theme.Fonts.headline())
                .foregroundStyle(Theme.Colors.ink)
            Text("Dictation and notes need an approved \(name) key. You can record now. After approval, VoiceiQ sends saved recordings awaiting transcription to \(name).")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
            Button("Add or approve your \(name) key", action: addKey).buttonStyle(.compactPrimary)
        }
    }
}
