import AppKit
import Combine
import ServiceManagement
import SwiftUI
import VoiceIQCore

/// The one app window — System Settings idiom: icon-tile sidebar, grouped detail.
/// Your data (History, Dictionary) on top; app configuration below.
@MainActor
final class MainWindowController: NSWindowController, NSWindowDelegate {
    private var hosting: NSHostingView<MainView>?
    private let model: MainWindowModel
    private var titleObserver: AnyCancellable?
    private let onClosed: () -> Void

    init(
        store: HistoryStore?,
        meetings: MeetingEngine,
        onRetry: @escaping (DictationRecord) -> Void,
        onDeleteAllHistory: @escaping () -> Void,
        onClosed: @escaping () -> Void
    ) {
        model = MainWindowModel()
        self.onClosed = onClosed
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 580),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = model.selection.title
        // Each pane shows its own title, so the titlebar would only repeat it.
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.center()
        super.init(window: window)
        // Meetings shows notes and transcript side by side once there is room,
        // so a resized window keeps its size. Set on the controller: it
        // overrides the window's own autosave name.
        windowFrameAutosaveName = "MainWindow"
        window.delegate = self
        // System Settings idiom: the titlebar names the selected pane (the app
        // name already anchors the sidebar header).
        titleObserver = model.$selection.sink { [weak window] section in
            window?.title = section.title
        }
        window.contentView = NSHostingView(rootView: MainView(
            model: model,
            store: store,
            meetings: meetings,
            onRetry: onRetry,
            onDeleteAllHistory: onDeleteAllHistory
        ))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func windowWillClose(_ notification: Notification) {
        // Wait until AppKit removes the closing window before checking for other windows.
        Task { @MainActor [onClosed] in onClosed() }
    }

    func show(section: MainSection) {
        model.selection = section
        showWindow(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// Puts the cursor in Dictionary's add row.
    func requestAddWord() {
        model.addWordRequested = true
    }
}

enum MainSection: String, CaseIterable, Identifiable {
    case history, meetings, dictionary, cost
    case general, dictation, privacy, advanced
    case about
    var id: String { rawValue }

    var title: String {
        switch self {
        case .history: return "History"
        case .meetings: return "Meetings"
        case .dictionary: return "Dictionary"
        case .cost: return "Cost Analysis"
        case .general: return "General"
        case .dictation: return "Dictation"
        case .privacy: return "Privacy & Storage"
        case .advanced: return "Advanced"
        case .about: return "About"
        }
    }

    var icon: String {
        switch self {
        case .history: return "clock"
        case .meetings: return "person.2"
        case .dictionary: return "character.book.closed"
        case .cost: return "chart.bar"
        case .general: return "gearshape"
        case .dictation: return "waveform"
        case .privacy: return "hand.raised"
        case .advanced: return "slider.horizontal.3"
        case .about: return "info.circle"
        }
    }

    static let dataSections: [MainSection] = [.history, .meetings, .dictionary, .cost]
    static let settingsSections: [MainSection] = [.general, .dictation, .privacy, .advanced, .about]
}

@MainActor
final class MainWindowModel: ObservableObject {
    @Published var selection: MainSection = .history
    @Published var addWordRequested = false
}

private struct MainView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var model: MainWindowModel
    let store: HistoryStore?
    let meetings: MeetingEngine
    let onRetry: (DictationRecord) -> Void
    let onDeleteAllHistory: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            // Divider() stops at the safe-area top, so the line ended below the
            // transparent titlebar. A rectangle can extend into it.
            Rectangle()
                .fill(Color(nsColor: .separatorColor))
                .frame(width: 1)
                .ignoresSafeArea(.container, edges: .top)
            detail
        }
        .frame(minWidth: 880, minHeight: 580)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            // Loose PNGs, not an asset catalog: SwiftUI's Image(name) only
            // searches the catalog, so go through the bundle.
            Image(nsImage: Bundle.main.image(forResource: colorScheme == .dark ? "SidebarLogoDark" : "SidebarLogo") ?? NSImage())
                .resizable()
                .scaledToFit()
                .frame(height: 28)
                .accessibilityLabel("VoiceiQ")
                .padding(.horizontal, 14)
                .padding(.top, 20)
                .padding(.bottom, 12)
            ForEach(MainSection.dataSections) { section in
                SidebarRow(section: section, selected: model.selection == section) {
                    model.selection = section
                }
            }
            Text("Settings")
                .font(VoiceIQUI.TypeScale.labelSmall())
                .foregroundStyle(VQ.Colors.muted)
                .padding(.horizontal, 14)
                .padding(.top, 16)
                .padding(.bottom, 4)
            ForEach(MainSection.settingsSections) { section in
                SidebarRow(section: section, selected: model.selection == section) {
                    model.selection = section
                }
            }
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(width: 210)
        .background {
            VQ.Colors.grouped
                .ignoresSafeArea(.container, edges: .top)
        }
    }

    @ViewBuilder
    private var detail: some View {
        Group {
            switch model.selection {
            case .history:
                if let store {
                    HistoryPane(store: store, usage: UsageMeter.store, onRetry: onRetry)
                } else {
                    ContentUnavailableView("History unavailable", systemImage: "clock.badge.exclamationmark")
                }
            case .meetings:
                MeetingsPane(engine: meetings, store: meetings.store)
            case .dictionary:
                DictionaryView(addWordRequested: $model.addWordRequested)
            case .cost:
                if let usage = UsageMeter.store {
                    CostPane(store: usage)
                } else {
                    ContentUnavailableView("Cost tracking unavailable", systemImage: "dollarsign.circle")
                }
            case .general:
                GeneralPane().formStyle(.grouped).scrollContentBackground(.hidden)
            case .dictation:
                DictationPane().formStyle(.grouped).scrollContentBackground(.hidden)
            case .privacy:
                PrivacyPane(onDeleteAllHistory: onDeleteAllHistory).formStyle(.grouped).scrollContentBackground(.hidden)
            case .advanced:
                AdvancedPane().formStyle(.grouped).scrollContentBackground(.hidden)
            case .about:
                AboutPane()
            }
        }
        // The title sits over the sidebar, so every pane starts at the window's
        // top edge with its own padding instead of below an empty titlebar strip.
        .ignoresSafeArea(.container, edges: .top)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // Data panes read on the white canvas; settings sit on the grey
        // grouped page under their white cards (docs/design/redesign-2026-11.md).
        .background {
            (MainSection.settingsSections.contains(model.selection) ? VQ.Colors.grouped : VQ.Colors.canvas)
                .ignoresSafeArea(.container, edges: .top)
        }
    }
}

private struct SidebarRow: View {
    let section: MainSection
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: section.icon)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(selected ? VQ.Colors.ink : VQ.Colors.ink2)
                    .frame(width: 20)
                Text(section.title)
                    .font(GTFont.flex(13, weight: selected ? 560 : 400))
                    .foregroundStyle(selected ? VQ.Colors.ink : VQ.Colors.ink2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: VQ.Radius.control)
                    .fill(selected ? VQ.Colors.fill
                          : hovering ? VQ.Colors.fill.opacity(0.5)
                          : .clear)
            )
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct GeneralPane: View {
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "General", subtitle: "Choose whether VoiceiQ opens when you sign in to this Mac.")
            Form {
                Section {
                    Toggle("Start VoiceiQ at login", isOn: $launchAtLogin)
                        .onChange(of: launchAtLogin) { _, enabled in
                            // The failure-path revert below re-enters onChange with the
                            // inverted value — this guard stops the bounce from calling
                            // into SMAppService a second time.
                            guard enabled != (SMAppService.mainApp.status == .enabled) else { return }
                            do {
                                if enabled {
                                    try SMAppService.mainApp.register()
                                } else {
                                    try SMAppService.mainApp.unregister()
                                }
                            } catch {
                                Log.ui.error("launch-at-login toggle failed: \(error)")
                                launchAtLogin = SMAppService.mainApp.status == .enabled
                            }
                        }
                }
            }
            .font(VoiceIQUI.TypeScale.body())
        }
        // The user can also change this in System Settings › General › Login Items.
        .onAppear { launchAtLogin = SMAppService.mainApp.status == .enabled }
    }
}

// MARK: - Privacy & Storage

struct PrivacyPane: View {
    let onDeleteAllHistory: () -> Void
    private let settings = SettingsStore()
    @State private var retentionDays = SettingsStore().audioRetentionDays
    @State private var transcriptRetentionDays = SettingsStore().transcriptRetentionDays
    @State private var confirmingDelete = false
    @StateObject private var cloud = CloudProviderSelection()

    var body: some View {
        let provider = cloud.provider
        VStack(spacing: 0) {
            PageHeader(title: "Privacy & Storage", subtitle: "What stays on this Mac, what leaves it, and how long it's kept.")
            Form {
                Section {
                    SearchablePicker("Keep audio recordings", selection: $retentionDays, options: [
                        SearchOption(value: -1, name: "Never (disables Retry)"), SearchOption(value: 1, name: "24 hours"),
                        SearchOption(value: 7, name: "7 days"), SearchOption(value: 30, name: "30 days"),
                        SearchOption(value: 0, name: "Forever"),
                    ])
                    .onChange(of: retentionDays) { _, days in
                        settings.setAudioRetentionDays(days)
                        // Off the main thread — the purge walks every recording folder
                        // and would hitch the pane with a large history (the 6h timer
                        // path already detaches).
                        Task.detached(priority: .utility) {
                            RetentionPolicy(audioRetentionDays: days).purgeExpiredAudio()
                        }
                    }
                    SearchablePicker("Keep dictations", selection: $transcriptRetentionDays, options: [
                        SearchOption(value: -1, name: "Never (no History)"), SearchOption(value: 1, name: "24 hours"),
                        SearchOption(value: 7, name: "7 days"), SearchOption(value: 30, name: "30 days"),
                        SearchOption(value: 365, name: "1 year"), SearchOption(value: 0, name: "Forever"),
                    ])
                    .onChange(of: transcriptRetentionDays) { _, days in
                        settings.setTranscriptRetentionDays(days)
                        Task.detached(priority: .utility) {
                            RetentionPolicy(transcriptRetentionDays: days).purgeExpiredTranscripts()
                        }
                    }
                } footer: {
                    Text("Dictations that still need you (a failed upload with Retry, text held for a password field) stay until you deal with them.")
                        .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                        .foregroundStyle(VQ.Colors.muted)
                }

                Section {
                    leaves("Audio", "Sent to \(provider.displayName) with your approved key")
                    leaves("Text around the cursor", "Sent with each dictation, so it fits the text already there")
                    leaves("Where you are typing", "App name, window title and browser page address, with each dictation")
                    leaves("Meeting audio", "Only if call recording is on; transcribed and turned into notes by \(provider.displayName)")
                    leaves("Dictionary terms", "Sent with each dictation and meeting notes, so names are spelled right")
                    leaves("Dictionary", "Synced to your iPhone through your iCloud account")
                    leaves("History", "Final text synced to your iPhone through your iCloud account")
                    leaves("Meetings", "Notes, transcripts, questions and speakers' voice prints synced to your iPhone through your iCloud account; recordings stay on this Mac")
                    leaves("Coding agents", "Only if you let them read History and meetings; what they read goes to their AI provider")
                    leaves("Screen snapshots", "Only if screen context is on; never stored")
                    leaves("Names on a call screen", "Read on this Mac while a meeting records; only the names go to \(provider.displayName) for notes")
                    leaves("Everything else", "Never leaves this Mac")
                } header: {
                    Text("What leaves your Mac")
                        .font(VoiceIQUI.TypeScale.labelSmall())
                } footer: {
                    Text("No middleman server, no account, no analytics, no keystroke logging. Only \(provider.displayName)\(provider == .gemini ? " (Google)" : ""), plus the AI providers of any coding agents you let read History and meetings.")
                        .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                        .foregroundStyle(VQ.Colors.muted)
                }

                Section {
                    Button("Delete All History…", role: .destructive) {
                        confirmingDelete = true
                    }
                    .confirmationDialog(
                        "Delete all dictation history? Audio and transcripts will be removed from this Mac.",
                        isPresented: $confirmingDelete
                    ) {
                        Button("Delete Everything", role: .destructive) { onDeleteAllHistory() }
                    }
                }
            }
            .font(VoiceIQUI.TypeScale.body())
        }
    }

    /// One "What leaves your Mac" row: the data, with where it goes under it.
    private func leaves(_ label: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
            Text(detail)
                .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                .foregroundStyle(VQ.Colors.muted)
        }
    }
}

// MARK: - Advanced

struct AdvancedPane: View {
    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Advanced", subtitle: "Your AssemblyAI and Gemini keys and models, coding agent access, and logs.")
            Form {
                ProviderKeySection(provider: .assemblyAI)
                ProviderKeySection(provider: .gemini)
                WritingModelSection(provider: .assemblyAI)
                WritingModelSection(provider: .gemini)

                AgentAccessSection()

                DebugLogSection()
            }
            .font(VoiceIQUI.TypeScale.body())
        }
    }
}

/// One provider's key: paste, check and save it, or remove it, and use it
/// for dictation and meetings when another provider is in use.
private struct ProviderKeySection: View {
    let provider: CloudProvider
    @State private var apiKey = ""
    @State private var keyStatus: KeyStatus = .missing
    @State private var inUse = false
    @State private var confirmingRemove = false
    /// What the provider said when it refused the key.
    @State private var reason: String?
    @State private var approved = false

    enum KeyStatus { case missing, stored, validating, valid, invalid, saveFailed, savedOffline, approvalFailed }

    @State private var hasStoredKey = false

    var body: some View {
        Section {
            HStack {
                LabeledContent("API key") {
                    SecureField("", text: $apiKey, prompt: Text(hasStoredKey ? "••••••••  (stored in Keychain)" : "Paste your key"))
                        .labelsHidden()
                        .font(VoiceIQUI.TypeScale.code)
                        .multilineTextAlignment(.trailing)
                }
                keyStatusBadge
            }
            if keyStatus == .invalid {
                Text(rejection)
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VoiceIQUI.Colors.error)
            }
            if keyStatus == .saveFailed {
                Text("Couldn't save the key to your Keychain. Try again.")
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VoiceIQUI.Colors.error)
            }
            if keyStatus == .approvalFailed {
                Text("Couldn't save your approval. Uploads to \(provider.displayName) are blocked. Choose Allow uploads to try again.")
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VoiceIQUI.Colors.error)
            }
            if keyStatus == .savedOffline {
                Text("You look offline — key saved; it'll be checked on your first dictation.")
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VQ.Colors.muted)
            }
            if !approved {
                Text("Allow \(provider.displayName) to receive dictation and meeting audio, including recordings waiting for retry, and text for writing on this Mac.")
                if hasStoredKey {
                    Button("Allow uploads to \(provider.displayName)") { allowUploads() }
                        .disabled(keyStatus == .validating)
                }
            }
            HStack {
                Button(approved ? "Save & Validate" : "Save & allow uploads") { saveAndValidate() }
                    .disabled(keyStatus == .validating || apiKey.trimmingCharacters(in: .whitespaces).isEmpty)
                if hasStoredKey {
                    if approved, !inUse {
                        Button("Use \(provider.displayName)") { SettingsStore().setCloudProvider(provider) }
                            .disabled(keyStatus == .validating)
                    }
                    Button("Remove Key…", role: .destructive) { confirmingRemove = true }
                        .disabled(keyStatus == .validating)
                        .confirmationDialog("Remove your \(provider.displayName) key?", isPresented: $confirmingRemove) {
                            Button("Remove Key", role: .destructive) { removeKey() }
                        } message: {
                            Text("With iCloud Keychain on, it's removed from your iPhone and iPad too.")
                        }
                }
                Spacer()
                Link(provider == .gemini ? "Get a key from Google AI Studio" : "Get a key from AssemblyAI", destination: provider.keysURL)
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VQ.Colors.accent)
                    .tint(VQ.Colors.accent)
            }
        } header: {
            Text("\(provider.displayName) key\(inUse && approved && hasStoredKey ? " · in use" : "")")
                .font(VoiceIQUI.TypeScale.labelSmall())
        } footer: {
            Text(footer)
                .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                .foregroundStyle(VQ.Colors.muted)
        }
        .onAppear(perform: refresh)
        // Key saved elsewhere (onboarding, dev-file migration, another device
        // through iCloud Keychain) or the provider changed while this pane is
        // open: refresh the badge, but never clobber in-flight feedback unless
        // the key is gone.
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            guard KeychainStore.affectsModelKey(note.object), keyStatus != .validating else { return }
            readKeychain()
            let remote = note.userInfo?[KeychainStore.changedOnOtherDevice] as? Bool == true
            if remote || !hasStoredKey || keyStatus == .missing || (approved && keyStatus == .approvalFailed) {
                keyStatus = hasStoredKey ? .stored : .missing
            }
        }
    }

    /// Why a key wasn't saved, said on a first key as on a replacement.
    private var rejection: String {
        let who = provider == .gemini ? "Google" : "AssemblyAI"
        let said = reason.map { " \(who) said: \($0)" } ?? ""
        let saved = hasStoredKey ? " Your saved key is unchanged." : " Nothing was saved."
        return "\(who) didn't accept that key.\(said)\(saved)"
    }

    private var footer: String {
        let sync = "Stored in your Keychain and only ever sent to \(provider == .gemini ? "Google" : "AssemblyAI"). With iCloud Keychain on, it syncs to your iPhone and iPad, and removing it here removes it there too."
        switch provider {
        case .assemblyAI:
            return "Use your own AssemblyAI account for cloud transcription, the writing step and meetings. \(sync)"
        case .gemini:
            return "Or use a Gemini API key from Google AI Studio: Gemini Transcribe 1 transcribes and Gemini 3.8 Flash writes. Pick the provider in Settings → Dictation. A free-tier key lets Google use what it receives to improve its products. \(sync)"
        }
    }

    private func readKeychain() {
        approved = KeychainStore.hasConsent(for: provider)
        hasStoredKey = KeychainStore.storedAPIKey(for: provider) != nil
        inUse = SettingsStore().cloudProvider == provider
    }

    private func refresh() {
        readKeychain()
        keyStatus = hasStoredKey ? .stored : .missing
    }

    private func allowUploads() {
        KeychainStore.recordConsent(for: provider)
        refresh()
        if hasStoredKey && !approved { keyStatus = .approvalFailed }
    }

    @ViewBuilder
    private var keyStatusBadge: some View {
        switch keyStatus {
        case .missing:
            Image(systemName: "key.slash").foregroundStyle(VQ.Colors.muted)
        case .stored, .savedOffline:
            Image(systemName: "checkmark.circle").foregroundStyle(VQ.Colors.muted)
        case .validating:
            ProgressView().controlSize(.small)
        case .valid:
            Image(systemName: "checkmark.circle").foregroundStyle(VoiceIQUI.Colors.success)
        case .invalid, .saveFailed, .approvalFailed:
            Image(systemName: "xmark.circle.fill").foregroundStyle(VoiceIQUI.Colors.error)
        }
    }

    private func saveAndValidate() {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        // Only the explicit “Save & allow uploads” button grants permission.
        let requestedApproval = !approved
        keyStatus = .validating
        Task {
            let check = provider == .gemini ? await GeminiClient(apiKey: { key }).validateKey()
                                            : await AssemblyAIClient(apiKey: { key }).validateKey()
            // Same rule as onboarding: a key the server REJECTED never gets
            // saved, but a check we simply could not perform must not wall the
            // user out.
            switch check {
            case .valid, .unreachable:
                if KeychainStore.saveAPIKey(key, for: provider) {
                    apiKey = ""
                    if requestedApproval { allowUploads() } else { refresh() }
                    guard approved, hasStoredKey else { return }
                    keyStatus = check == .valid ? .valid : .savedOffline
                } else {
                    // A green check over a lost key is the worst possible lie.
                    readKeychain()
                    keyStatus = .saveFailed
                }
            case .rejected(let message):
                readKeychain()
                reason = message
                keyStatus = .invalid
            }
        }
    }

    private func removeKey() {
        KeychainStore.deleteAPIKey(for: provider, notify: true)
        apiKey = ""
        refresh()
    }
}

/// The writing model a provider uses, overridable because models get
/// renamed. Placeholders derive from the real defaults: a hardcoded string
/// went stale the day the preview model was retired (dogfood).
private struct WritingModelSection: View {
    let provider: CloudProvider
    private let settings = SettingsStore()
    @State private var writingModel = ""

    var body: some View {
        Section {
            LabeledContent("Writing model") {
                TextField("", text: $writingModel,
                          prompt: Text(provider == .gemini ? GeminiConfig.defaultWritingModel : AssemblyAIConfig.defaultWritingModel))
                    .labelsHidden()
                    .font(VoiceIQUI.TypeScale.code)
                    .multilineTextAlignment(.trailing)
            }
            .onChange(of: writingModel) { _, value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                let model = trimmed.isEmpty ? nil : trimmed
                if provider == .gemini { settings.setGeminiWritingModelOverride(model) } else { settings.setWritingModelOverride(model) }
            }
        } header: {
            Text(provider.displayName)
                .font(VoiceIQUI.TypeScale.labelSmall())
        } footer: {
            Text(provider == .gemini
                 ? "With Gemini as the provider, this model writes each dictation by the writing rules, and writes meeting notes and answers meeting questions; Gemini Transcribe 1 always transcribes. Leave blank for the default — every edit saves as you type."
                 : "The writing model on AssemblyAI's LLM Gateway writes each dictation's transcript by the writing rules; it also writes meeting notes and answers meeting questions. Models get renamed — override here if one stops answering. Leave blank for the default — every edit saves as you type.")
                .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                .foregroundStyle(VQ.Colors.muted)
        }
        .onAppear {
            writingModel = (provider == .gemini ? settings.geminiWritingModelOverride : settings.writingModelOverride) ?? ""
        }
    }
}

// MARK: - About

struct AboutPane: View {
    private var version: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        return "Version \(short) (\(Bundle.main.buildNumber))"
    }

    var body: some View {
        VStack(spacing: VoiceIQUI.Spacing.m) {
            Spacer()
            if let icon = NSApp.applicationIconImage ?? NSImage(named: NSImage.applicationIconName) {
                Image(nsImage: icon)
                    .resizable()
                    .frame(width: 96, height: 96)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 4) {
                // The wordmark spelling, not the bundle display name.
                Text("VoiceiQ")
                    .font(VoiceIQUI.TypeScale.display())
                    .foregroundStyle(VoiceIQUI.Colors.onSurface)
                Text(version)
                    .font(VoiceIQUI.TypeScale.body())
                    .foregroundStyle(VoiceIQUI.Colors.onSurfaceVariant)
            }
            UpdateControls()
                .padding(.top, VoiceIQUI.Spacing.m)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct UpdateControls: View {
    @ObservedObject private var updater = AppUpdater.shared

    var body: some View {
        VStack(spacing: VoiceIQUI.Spacing.m) {
            HStack(spacing: VoiceIQUI.Spacing.s) {
                Button("Check for Updates…") { updater.checkForUpdates() }
                    .disabled(!updater.canCheckForUpdates)
                // Automatic updates install without showing their notes.
                Button("Release Notes") {
                    NSWorkspace.shared.open(URL(string: "https://github.com/Srini-B/voiceiq-dictation/releases")!)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecksForUpdates)
                Toggle("Download and install updates automatically", isOn: $updater.automaticallyDownloadsUpdates)
                    .disabled(!updater.automaticallyChecksForUpdates)
            }
            .toggleStyle(.checkbox)
            .font(VoiceIQUI.TypeScale.body())
        }
    }
}
