import SwiftUI
import UniformTypeIdentifiers

extension GranolaCSV: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { $0.data }
    }
}

/// Shared by the Mac meeting list and the iPhone Notes tab.
@MainActor
public struct MeetingFileSheet: View {
    public enum Action: Identifiable {
        case importFiles, exportCSV
        public var id: Self { self }
    }

    private enum Step {
        case idle, reading
        case exporting, exported(Int)
        case preview(GranolaImportPlan)
        case importing(done: Int, of: Int)
        case finished(GranolaImportReport)
        case failed(String)
    }

    private let store: MeetingStore
    private let action: Action
    private let onImport: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var step = Step.idle
    @State private var picking = false
    @State private var saving = false
    @State private var csv: GranolaCSV?
    @State private var types = Self.granolaTypes

    private static var granolaTypes: [UTType] { [.zip, .commaSeparatedText] }
    /// Markdown has no type of its own on iOS; its extension finds it there.
    private static var markdownTypes: [UTType] {
        [.plainText, .zip] + ["md", "markdown", "mdown", "vtt"].compactMap { UTType(filenameExtension: $0) }
    }

    public init(_ action: Action, store: MeetingStore, onImport: @escaping () -> Void) {
        self.store = store
        self.action = action
        self.onImport = onImport
    }

    private var mustStayOpen: Bool {
        switch step {
        case .reading, .importing, .exporting: return true
        case .preview(let plan): return plan.new.isEmpty && plan.updated.isEmpty && plan.recordsBaselines
        case .idle, .failed, .finished, .exported: return false
        }
    }

    private var closeButton: Button<Text>? {
        switch step {
        case .idle, .failed: return Button("Cancel") { dismiss() }
        case .finished, .exported: return Button("Done") { dismiss() }
        default: return nil
        }
    }

    public var body: some View {
        let title = action == .importFiles ? "Import" : "Export"
        Group {
            #if os(macOS)
            VStack(spacing: 0) {
                HStack {
                    Text(title).font(.headline)
                    Spacer()
                    if let closeButton { closeButton.keyboardShortcut(.cancelAction) }
                }
                .padding(.horizontal)
                .frame(height: 52)
                Divider()
                fileForm
            }
            .frame(width: 480, height: 400)
            #else
            NavigationStack {
                fileForm
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        if let closeButton {
                            ToolbarItem(placement: .topBarTrailing) { closeButton }
                        }
                    }
            }
            #endif
        }
        .interactiveDismissDisabled(mustStayOpen)
        .fileExporter(isPresented: $saving, item: csv, defaultFilename: "VoiceiQ-meetings.csv") { result in
            switch result {
            case .success: step = .exported(csv?.count ?? 0)
            case .failure(let error): step = .failed(error.localizedDescription)
            }
            csv = nil
        } onCancellation: {
            csv = nil
            step = .idle
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: types, allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls) where !urls.isEmpty: read(urls)
            case .success: break
            case .failure(let error): step = .failed(error.localizedDescription)
            }
        }
    }

    private var fileForm: some View {
        VStack(spacing: 0) {
            Form { content }.formStyle(.grouped)
            if case .preview(let plan) = step {
                Divider()
                HStack {
                    if !mustStayOpen {
                        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                            .layoutPriority(1)
                    }
                    Spacer(minLength: 0)
                    if !plan.new.isEmpty || !plan.updated.isEmpty {
                        let counts = [
                            plan.new.isEmpty ? nil : "\(plan.new.count) new",
                            plan.updated.isEmpty ? nil : "\(plan.updated.count) to update",
                        ]
                        Text(counts.compactMap { $0 }.joined(separator: ", "))
                            .font(.footnote).foregroundStyle(VQ.Colors.muted)
                            .multilineTextAlignment(.trailing)
                    }
                    Button(action(plan)) { run(plan) }
                        .layoutPriority(1)
                        .buttonStyle(.borderedProminent)
                        .tint(VQ.Colors.accentFill)
                        .disabled(plan.new.isEmpty && plan.updated.isEmpty && !plan.recordsBaselines)
                }
                .padding()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .idle:
            pickers
        case .exporting:
            ProgressView("Preparing meetings…")
        case .exported(let count):
            Label("Exported \(meetings(count))", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .reading:
            HStack { ProgressView().controlSize(.small); Text("Reading…").foregroundStyle(VQ.Colors.muted) }
        case .preview(let plan):
            preview(plan)
        case .importing(let done, let total):
            if total == 0 {
                ProgressView("Saving…")
            } else {
                ProgressView(value: Double(done), total: Double(total)) { Text("Importing \(done) of \(total) meetings…") }
            }
        case .finished(let report):
            Label(headline(report), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            LabeledContent("New", value: "\(report.imported)")
            LabeledContent("Updated", value: "\(report.updated)")
            LabeledContent("Skipped", value: "\(report.unchanged + report.skipped.count)")
            skipped(report.skipped, unchanged: report.unchanged)
            if !report.failed.isEmpty {
                Label("Couldn't import \(meetings(report.failed.count))", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                ForEach(report.failed) { failure in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(failure.title ?? failure.place)
                        Text("\(failure.place) · \(failure.reason)").font(.footnote).foregroundStyle(VQ.Colors.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if report.updated > 0 { Text(Self.keptNote).foregroundStyle(VQ.Colors.muted) }
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            pickers
        }
    }

    @ViewBuilder
    private var pickers: some View {
        switch action {
        case .importFiles:
            Section {
                Button("Choose CSV or ZIP…") { types = Self.granolaTypes; picking = true }
                Button("Choose Markdown, text or WebVTT…") { types = Self.markdownTypes; picking = true }
            }
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    LabeledContent("Granola", value: "CSV, ZIP or Markdown")
                    LabeledContent("Otter", value: "Plain text (.txt)")
                    LabeledContent("Fireflies", value: "Markdown (.md)")
                    LabeledContent("Zoom", value: "Markdown or WebVTT (.vtt)")
                    LabeledContent("Google Meet", value: "Markdown (.md)")
                }
                .accessibilityElement(children: .contain)
            } header: {
                Text("Supported apps and files")
            } footer: {
                Text("VoiceiQ reads files without connecting to your accounts. In Granola, choose Settings › Profile › Generate CSV. For other apps, choose one file per meeting or a ZIP of Markdown or WebVTT files.")
            }
        case .exportCSV:
            Section {
                Button("Export") {
                    step = .exporting
                    Task {
                        let store = store
                        do {
                            csv = try await Task.detached(priority: .userInitiated) { try GranolaCSV.export(store) }.value
                            saving = true
                        } catch {
                            step = .failed(error.localizedDescription)
                        }
                    }
                }
            } footer: {
                Text("VoiceiQ saves all meetings on this device in one Granola-compatible CSV file. It includes participant names, notes and transcripts, without audio or folders. Keep it private.")
            }
        }
    }

    @ViewBuilder
    private func preview(_ plan: GranolaImportPlan) -> some View {
        LabeledContent("Meetings found", value: "\(plan.total)")
        LabeledContent("New", value: "\(plan.new.count)")
        if let first = plan.new.first, let last = plan.new.last {
            LabeledContent("From", value: first.createdAt.formatted(date: .abbreviated, time: .omitted)
                           + " to " + last.createdAt.formatted(date: .abbreviated, time: .omitted))
        }
        LabeledContent("Changed since the last import, to update", value: "\(plan.updated.count)")
        LabeledContent("To skip", value: "\(plan.unchanged.count + plan.skipped.count)")
        list("New meetings", plan.new)
        list("Meetings to update", plan.updated)
        skipped(plan.skipped, unchanged: plan.unchanged.count)
        if !plan.updated.isEmpty { Text(Self.keptNote).foregroundStyle(VQ.Colors.muted) }
    }

    private static var keptNote: String { "Updating keeps your titles, folders, speaker names and chats, and any notes or transcript you changed in VoiceiQ. Anything removed there since is removed here too." }

    private func meetings(_ count: Int) -> String { count == 1 ? "1 meeting" : "\(count) meetings" }

    private func action(_ plan: GranolaImportPlan) -> String {
        if !plan.new.isEmpty || !plan.updated.isEmpty { return "Import" }
        return plan.recordsBaselines ? "Done" : "Nothing to import"
    }

    private func headline(_ report: GranolaImportReport) -> String {
        switch (report.imported, report.updated) {
        case (0, 0): return "Nothing new to import"
        case (let new, 0): return "Imported \(meetings(new))"
        case (0, let updated): return "Updated \(meetings(updated))"
        case (let new, let updated): return "Imported \(meetings(new)), updated \(updated)"
        }
    }

    @ViewBuilder
    private func list(_ title: String, _ meetings: [GranolaMeeting]) -> some View {
        if !meetings.isEmpty {
            DisclosureGroup(title) {
                // Newest first, as Meetings lists them.
                ForEach(Array(meetings.reversed().prefix(200).enumerated()), id: \.offset) { _, meeting in
                    LabeledContent(meeting.title, value: GranolaImport.place(meeting.createdAt))
                }
                if meetings.count > 200 { Text("and \(meetings.count - 200) more").foregroundStyle(VQ.Colors.muted) }
            }
        }
    }

    /// Why each was skipped: already here with nothing new, or a row's reason.
    @ViewBuilder
    private func skipped(_ skipped: [GranolaSkip], unchanged: Int) -> some View {
        if unchanged > 0 || !skipped.isEmpty {
            DisclosureGroup("Why some are skipped") {
                if unchanged > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(meetings(unchanged)) already in VoiceiQ")
                        Text("Unchanged since the last import, or changed only where you've edited them in VoiceiQ")
                            .font(.footnote).foregroundStyle(VQ.Colors.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(skipped) { skip in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(skip.title ?? skip.place)
                        Text((skip.title == nil ? "" : "\(skip.place) · ") + skip.reason)
                            .font(.footnote).foregroundStyle(VQ.Colors.muted)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    private func read(_ urls: [URL]) {
        step = .reading
        Task {
            let store = store
            let result = await Task.detached(priority: .userInitiated) {
                Result { GranolaImport.plan(try GranolaImport.read(urls), store: store) }
            }.value
            switch result {
            case .success(let plan): step = .preview(plan)
            case .failure(let error): step = .failed(error.localizedDescription)
            }
        }
    }

    private func run(_ plan: GranolaImportPlan) {
        let total = plan.new.count + plan.updated.count
        step = .importing(done: 0, of: total)
        Task {
            let report = await GranolaImport.run(plan, store: store) { step = .importing(done: $0, of: total) }
            onImport()
            step = .finished(report)
        }
    }
}
