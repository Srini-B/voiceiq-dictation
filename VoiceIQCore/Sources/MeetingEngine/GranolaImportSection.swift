import SwiftUI
import UniformTypeIdentifiers

extension GranolaCSV: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { $0.data }
    }
}

/// Import from Granola, or from Markdown notes: pick the export's ZIP or the
/// files, see what they hold and what is already here, import, then read
/// what happened. Shared by the macOS and iOS settings.
@MainActor
public struct GranolaImportSection<Header: View>: View {
    private enum Step {
        case idle, reading
        case exporting, exported(Int)
        case preview(GranolaImportPlan)
        case importing(done: Int, of: Int)
        case finished(GranolaImportReport)
        case failed(String)
    }

    private let store: MeetingStore
    private let header: Header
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

    public init(store: MeetingStore = MeetingStore(), @ViewBuilder header: () -> Header) {
        self.store = store
        self.header = header()
    }

    public var body: some View {
        Section {
            content
        } header: {
            header
        } footer: {
            Text("To import from Granola, choose the ZIP or CSV from Settings › Profile › Generate CSV. For Markdown or text, choose one file per meeting.\n\nExport saves all meetings on this device in one Granola CSV. It includes participant names, notes and transcripts, without audio or folders. Keep the file private.")
                .foregroundStyle(VQ.Colors.muted)
        }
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

    @ViewBuilder
    private var content: some View {
        switch step {
        case .idle:
            pickers
        case .exporting:
            ProgressView("Preparing meetings…")
        case .exported(let count):
            Label("Exported \(meetings(count))", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            Button("Done") { step = .idle }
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
            Button("Done") { step = .idle }
        case .failed(let reason):
            Label(reason, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
            pickers
        }
    }

    @ViewBuilder
    private var pickers: some View {
        Button("Import from Granola…") { types = Self.granolaTypes; picking = true }
        Button("Import Markdown notes…") { types = Self.markdownTypes; picking = true }
        Button("Export all meetings as Granola CSV…") {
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
        HStack {
            // With only baselines to save, the one way out saves them.
            if !plan.new.isEmpty || !plan.updated.isEmpty || !plan.recordsBaselines {
                Button("Cancel") { step = .idle }
            }
            Spacer()
            Button(action(plan)) { run(plan) }
                .buttonStyle(.borderedProminent)
                .tint(VQ.Colors.accentFill)
                .disabled(plan.new.isEmpty && plan.updated.isEmpty && !plan.recordsBaselines)
        }
    }

    private static var keptNote: String { "Updating keeps your titles, folders, speaker names and chats, and any notes or transcript you changed in VoiceiQ. Anything removed there since is removed here too." }

    private func meetings(_ count: Int) -> String { count == 1 ? "1 meeting" : "\(count) meetings" }

    private func action(_ plan: GranolaImportPlan) -> String {
        switch (plan.new.count, plan.updated.count) {
        case (0, 0): return plan.recordsBaselines ? "Done" : "Nothing to import"
        case (let new, 0): return "Import \(meetings(new))"
        case (0, let updated): return "Update \(meetings(updated))"
        case (let new, let updated): return "Import \(new), update \(updated)"
        }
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
            step = .finished(report)
        }
    }
}
