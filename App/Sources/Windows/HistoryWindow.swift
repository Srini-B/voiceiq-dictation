import AppKit
import SwiftUI
import VoiceIQCore

/// The History pane of the main window: proof that nothing is ever lost.
/// Stats, search and the day-grouped list on the left; the selected
/// dictation on the right with audio playback, retry, copy and delete.
struct HistoryPane: View {
    let store: HistoryStore
    var usage: UsageStore?
    let onRetry: (DictationRecord) -> Void

    @State private var query = ""
    @State private var records: [DictationRecord] = []
    @State private var costs: [String: Double] = [:]
    @State private var stats = HistoryStore.Stats(totalWords: 0, totalDictations: 0, averageWPM: 0)
    @AppStorage("historyStatsPeriod") private var statsPeriod = HistoryStore.StatsPeriod.allTime
    @State private var selection: String?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @State private var showAllAttention = false
    @State private var confirmingDiscardAll = false
    /// The row whose ⋯ button shows a checkmark after its Copy, for 1.5 s;
    /// a new token per Copy restarts the 1.5 s.
    @State private var copiedID: String?
    @State private var copyToken: UUID?
    @Environment(\.colorScheme) private var scheme
    private var grad: CGFloat { scheme == .dark ? 25 : 0 }

    var body: some View {
        Group {
            // Stats outlive History, so the sidebar stays after it is cleared.
            if records.isEmpty && query.isEmpty && stats.activeDays == 0 {
                emptyState
            } else {
                HStack(spacing: 0) {
                    sidebar.frame(width: 300)
                    // Same as Meetings: a rectangle reaches the top edge under the transparent titlebar.
                    Rectangle()
                        .fill(Color(nsColor: .separatorColor))
                        .frame(width: 1)
                        .ignoresSafeArea(.container, edges: .top)
                    Group {
                        if let record = selected {
                            DictationDetail(
                                record: record,
                                calls: usage?.records(forSession: record.id) ?? [],
                                onRetry: { onRetry(record) },
                                onDelete: { delete(record) }
                            )
                            .id(record.id)
                        } else {
                            ContentUnavailableView("No Dictation Selected", systemImage: "waveform")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
        .onAppear(perform: reload)
        // Cancelled when the pane goes away, unlike a stored Task.
        .task(id: copyToken) {
            guard let token = copyToken else { return }
            try? await Task.sleep(for: .seconds(1.5))
            // A newer Copy owns the checkmark, even before this task is cancelled.
            if !Task.isCancelled, copyToken == token { copiedID = nil; copyToken = nil }
        }
        // No stale checkmark when the pane comes back.
        .onDisappear { copiedID = nil; copyToken = nil }
        // Live pane: dictations landing, retries draining, and deletions all
        // announce themselves — no polling, no guessed delays.
        .onReceive(
            NotificationCenter.default.publisher(for: .gtHistoryDidChange)
                .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
        ) { _ in
            reload()
        }
    }

    private var selected: DictationRecord? { records.first { $0.id == selection } }

    // MARK: - Sidebar (stats + search + list)

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: VoiceIQUI.Spacing.s) {
                HStack(spacing: VoiceIQUI.Spacing.xs) {
                    Text("History")
                        .font(VoiceIQUI.TypeScale.display(grad: grad))
                        .foregroundStyle(VQ.Colors.ink)
                    Spacer(minLength: 0)
                    periodPicker
                }
                statsLine
                searchField
            }
            .padding(.horizontal, VQ.Spacing.page)
            .padding(.top, VoiceIQUI.Spacing.l)
            .padding(.bottom, VoiceIQUI.Spacing.xxs)
            recordList
        }
    }

    private var periodPicker: some View {
        SearchablePicker("", selection: $statsPeriod,
                         options: HistoryStore.StatsPeriod.allCases.map { SearchOption(value: $0, name: $0.title) })
        .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
        .fixedSize()
        .onChange(of: statsPeriod) { _, _ in reload() }
    }

    /// The totals in one muted line under the title; streaks and audio in its tooltip.
    private var statsLine: some View {
        let parts = [
            "\(stats.totalWords.formatted(.number.notation(.compactName))) words",
            stats.averageWPM > 0 ? "\(stats.averageWPM) wpm" : nil,
            stats.minutesSaved > 0 ? "\(stats.savedLabel) saved" : nil,
        ].compactMap { $0 }
        return Text(parts.joined(separator: " · "))
            .font(VoiceIQUI.TypeScale.label(grad: grad))
            .foregroundStyle(VQ.Colors.muted)
            .lineLimit(1)
            .monospacedDigit()
            .help("\(stats.totalDictations) dictations, \(stats.audioLabel) of audio. Streak: \(stats.currentStreak) days, longest \(stats.longestStreak), active on \(stats.activeDays) days")
    }

    private var searchField: some View {
        HStack(spacing: VoiceIQUI.Spacing.xs) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(VQ.Colors.muted)
            TextField("Search your dictations", text: $query)
                .focused($searchFocused)
                .textFieldStyle(.plain)
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .onChange(of: query) { _, _ in reloadRecords() }
        }
        .searchCapsule(focused: searchFocused)
    }

    // MARK: - List

    private var groupedTimeline: [(day: String, items: [DictationRecord])] {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.doesRelativeDateFormatting = true
        var groups: [(String, [DictationRecord])] = []
        for record in timeline {
            let day = formatter.string(from: record.startedAt)
            if groups.last?.0 == day {
                groups[groups.count - 1].1.append(record)
            } else {
                groups.append((day, [record]))
            }
        }
        return groups.map { (day: $0.0, items: $0.1) }
    }

    /// Rows needing action (retryable) — pinned above the timeline of words.
    private var attention: [DictationRecord] {
        records.filter { record in
            record.displayText.isEmpty || SessionMeta.Status(rawValue: record.status) == .queuedForRetry
                || SessionMeta.Status(rawValue: record.status) == .failed
        }
    }

    private var timeline: [DictationRecord] {
        records.filter { record in
            !record.displayText.isEmpty && SessionMeta.Status(rawValue: record.status) != .queuedForRetry
                && SessionMeta.Status(rawValue: record.status) != .failed
        }
    }

    private var recordList: some View {
        List(selection: $selection) {
            // Headings are rows, not Section headers: macOS pins the top
            // Section's header, clips it under the search field and draws a
            // rule under it, which read as a doubled line (cyron), as Meetings found.
            if !attention.isEmpty {
                attentionHeader
                    .padding(.top, VoiceIQUI.Spacing.xs)
                    .selectionDisabled()
                    .listRowSeparator(.hidden)
                // Capped shelf: attention must never bury the timeline of words.
                let shown = showAllAttention ? attention : Array(attention.prefix(3))
                ForEach(shown, id: \.id) { record in
                    // The heading sets the group off; no rule above its first row.
                    attentionRow(record).listRowSeparator(record.id == shown.first?.id ? .hidden : .automatic, edges: .top)
                }
                if attention.count > 3 {
                    Button(showAllAttention ? "Show less" : "Show \(attention.count - 3) more") {
                        showAllAttention.toggle()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(VQ.Colors.accent)
                    .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                    .selectionDisabled()
                }
            }
            ForEach(groupedTimeline, id: \.day) { group in
                Text(group.day)
                    .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                    .foregroundStyle(VQ.Colors.muted)
                    .padding(.top, VoiceIQUI.Spacing.xs)
                    .selectionDisabled()
                    .listRowSeparator(.hidden)
                    .accessibilityAddTraits(.isHeader)
                ForEach(group.items, id: \.id) { record in
                    row(record).listRowSeparator(record.id == group.items.first?.id ? .hidden : .automatic, edges: .top)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .focused($listFocused)
        // Row text lands on the page margin, under the title and search field.
        .padding(.horizontal, 8)
        .overlay { if records.isEmpty { Text(query.isEmpty ? "No dictations" : "No matches").foregroundStyle(VQ.Colors.muted) } }
        // ⌘C copies the selected dictation, as FluidVoice's history does (altic-dev/FluidVoice).
        .onCopyCommand {
            guard let text = selected?.displayText, !text.isEmpty else { return [] }
            return [NSItemProvider(object: text as NSString)]
        }
    }

    private var attentionHeader: some View {
        HStack(spacing: VoiceIQUI.Spacing.xxs) {
            Circle().fill(VQ.Colors.warning).frame(width: 6, height: 6)
            Text("Needs attention (\(attention.count))")
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(VQ.Colors.muted)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button("Discard All") {
                confirmingDiscardAll = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(VQ.Colors.accent)
            .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
            .confirmationDialog(
                "Discard all \(attention.count) recordings that need attention? Their audio will be deleted.",
                isPresented: $confirmingDiscardAll
            ) {
                Button("Discard \(attention.count) Recordings", role: .destructive) {
                    for record in attention {
                        store.delete(id: record.id, removeFolder: true)
                    }
                    reload()
                }
            }
        }
    }

    private func attentionRow(_ record: DictationRecord) -> some View {
        HStack(spacing: VoiceIQUI.Spacing.s) {
            VStack(alignment: .leading, spacing: 3) {
                Text(attentionTitle(record))
                    .font(VoiceIQUI.TypeScale.body(grad: grad))
                    .foregroundStyle(.primary)
                // One line joined with dots, as on the rows below; it fits beside Retry.
                Text([
                    record.targetAppName,
                    record.durationSeconds.map { String(format: "%.0fs", $0) },
                    record.startedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()),
                ].compactMap { $0 }.joined(separator: " · "))
                .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
                .foregroundStyle(selection == record.id ? AnyShapeStyle(.primary) : AnyShapeStyle(VQ.Colors.muted))
                .lineLimit(1)
            }
            Spacer()
            // Retry needs something to retry: no audio and no transcript is a
            // dead-end button that can only re-fail (production pass 2).
            if audioExists(record) || record.rawTranscript != nil {
                Button("Retry") {
                    onRetry(record)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.vertical, 3)
        .rowActions {
            if audioExists(record) || record.rawTranscript != nil {
                Button("Retry") { onRetry(record) }
                Divider()
            }
            Button("Discard Recording", role: .destructive) {
                store.delete(id: record.id, removeFolder: true)
                reload()
            }
        }
        .tag(record.id)
        .listRowBackground(ListSelectionBackground(selected: selection == record.id, focused: listFocused))
    }

    private func audioExists(_ record: DictationRecord) -> Bool {
        FileManager.default.fileExists(atPath: FileLayout.audioCAF(in: record.folderURL).path)
    }

    private func attentionTitle(_ record: DictationRecord) -> String {
        switch SessionMeta.Status(rawValue: record.status) {
        case .queuedForRetry:
            switch record.errorCode {
            case "approval": return "Waiting for an approved key"
            case "rate_limit": return "Rate limited. Will retry automatically."
            case "quota": return "Check your provider quota or balance"
            case "offline": return "Waiting for network"
            default: return "Waiting to transcribe"
            }
        case .failed where record.errorCode == "auth": return "Check your key in Settings → Advanced, then retry"
        case .cancelled:
            // Only claim "audio kept" when it actually is (retention truth).
            return audioExists(record)
                ? "Cancelled recording — audio kept"
                : "Cancelled recording — audio deleted by your retention setting"
        case .failed where record.errorCode == "audio_purged":
            return "Audio was deleted by your retention setting"
        case .failed where record.errorCode == "tooNoisy":
            return "Too noisy — no speech heard"
        case .failed where record.errorCode == "bad_request": return "Couldn't process this one"
        case .failed where record.errorCode == "model": return "Model not available to your key — see Settings → Advanced"
        case .failed: return "Transcription failed"
        default: return "Recovered recording"
        }
    }

    private func row(_ record: DictationRecord) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: VoiceIQUI.Spacing.xxs) {
                Text(record.startedAt.formatted(date: .omitted, time: .shortened))
                if let app = record.targetAppName {
                    Text("·")
                    Text(app).lineLimit(1)
                }
                if let duration = record.durationSeconds {
                    Text("·")
                    Text(MeetingPlaybackBar.clock(max(1, duration)))
                }
                if let cost = costs[record.id] {
                    Text("·")
                    Text(CostPane.money(cost))
                }
            }
            .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
            // Secondary on the blue selection read under 4.5:1, as on Meetings.
            .foregroundStyle(selection == record.id ? AnyShapeStyle(.primary) : AnyShapeStyle(VQ.Colors.muted))
            .monospacedDigit()
            Text(record.displayText.isEmpty ? "—" : record.displayText.prefix(220).split(whereSeparator: \.isNewline).joined(separator: " "))
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .lineLimit(2)
            statusChip(record)
        }
        .padding(.vertical, 5)
        .rowActions(done: copiedID == record.id) {
            Button("Copy") { copy(record) }
            if !record.isFromOtherDevice {
                Button("Retry Transcription") { onRetry(record) }
            }
            Divider()
            Button("Delete", role: .destructive) { delete(record) }
        }
        .tag(record.id)
        .listRowBackground(ListSelectionBackground(selected: selection == record.id, focused: listFocused))
    }

    @ViewBuilder
    private func statusChip(_ record: DictationRecord) -> some View {
        // Timeline rows all carry words; only paste-state chips remain relevant
        // (failures live in the Needs-attention shelf above).
        // On a selected row the chips follow its text, or they vanish into the selection fill.
        let selected = selection == record.id
        let quiet = selected ? AnyShapeStyle(.primary) : AnyShapeStyle(VQ.Colors.muted)
        let accent = selected ? AnyShapeStyle(.primary) : AnyShapeStyle(VoiceIQUI.Colors.primary)
        switch SessionMeta.Status(rawValue: record.status) {
        case .inserted where record.keptDraft != nil:
            // The field has the transcript as heard, or may hold neither text
            // (no transcript recorded); Copy has the written text.
            chip(record.keptDraft?.heard == nil ? "Not seen in the field" : "Kept as heard", color: quiet)
        case .awaitingChip:
            // Only trustworthy for a few minutes — the clipboard moves on.
            if Date().timeIntervalSince(record.startedAt) < 300 {
                chip("Ready to paste", color: accent)
            } else {
                chip("Wasn't pasted", color: quiet)
            }
        case .recovered:
            chip("Recovered", color: accent)
        case .heldSecure:
            chip("Kept — password field", color: quiet)
        case .cancelled:
            chip("Cancelled", color: quiet)
        default:
            EmptyView()
        }
    }

    /// Human words, never raw enum values, in the detail sheet.
    static func statusDisplayName(_ record: DictationRecord) -> String {
        if let origin = record.origin { return "Dictated on \(origin)" }
        // History and Paste last have the written text; the field has the transcript.
        if let kept = record.keptDraft {
            return kept.heard == nil ? "Couldn't see the text land: \(kept.reason)" : "Kept as heard: \(kept.reason)"
        }
        switch SessionMeta.Status(rawValue: record.status) {
        case .inserted: return "Inserted at the cursor"
        case .copiedToClipboard: return "Copied to the clipboard"
        case .awaitingChip: return "Ready to paste"
        case .recovered: return "Recovered — use Copy to grab the text"
        case .heldSecure: return "Kept — a password field was focused"
        case .queuedForRetry: return "Queued — retries automatically"
        case .cancelled: return "Cancelled"
        case .failed: return "Failed"
        case .silent: return "No speech detected"
        case .recording, .recorded, .transcribing, .none: return record.status
        }
    }

    private func chip<S: ShapeStyle>(_ text: String, color: S) -> some View {
        Text(text)
            .font(VoiceIQUI.TypeScale.labelSmall(grad: grad))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.12)))
    }

    private var emptyState: some View {
        VStack(spacing: VoiceIQUI.Spacing.m) {
            Spacer()
            Text("Nothing here yet")
                .font(VoiceIQUI.TypeScale.display(grad: grad))
            Text("Press \(SettingsStore().dictationTrigger.displayName) and say hello.")
                .font(VoiceIQUI.TypeScale.body(grad: grad))
                .foregroundStyle(VQ.Colors.muted)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func copy(_ record: DictationRecord) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(record.displayText, forType: .string)
        // As on iOS: Copy confirms itself for 1.5 s, here in the ⋯ button's place.
        copiedID = record.id
        copyToken = UUID()
        announceCopied()
    }

    private func delete(_ record: DictationRecord) {
        store.delete(id: record.id, removeFolder: true)
        reload()
    }

    private func reload() {
        reloadRecords()
        stats = store.stats(period: statsPeriod)
    }

    /// Search changes only the list; the stats ignore the query.
    private func reloadRecords() {
        records = store.records(matching: query.isEmpty ? nil : query)
        if selected == nil { selection = timeline.first?.id ?? attention.first?.id }
        costs = usage?.costBySession(ids: records.map(\.id)) ?? [:]
    }

}
