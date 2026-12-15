import SwiftUI
import VoiceIQBridge
import VoiceIQCore

/// The pages under Settings, in sidebar order.
enum SettingsSection: String, CaseIterable, Identifiable {
    case keys, keyboard, dictation, dictionary, privacy, cost, advanced
    var id: String { rawValue }

    static let primary: [SettingsSection] = [.keys, .keyboard, .dictation, .dictionary]
    static let secondary: [SettingsSection] = [.privacy, .cost, .advanced]

    var title: String {
        switch self {
        case .keys: return "Speech model"
        case .keyboard: return "Keyboard & Permissions"
        case .dictation: return "Dictation"
        case .dictionary: return "Dictionary"
        case .privacy: return "Privacy"
        case .cost: return "Cost"
        case .advanced: return "Advanced"
        }
    }

    var icon: String {
        switch self {
        case .keys: return "cpu"
        case .keyboard: return "keyboard"
        case .dictation: return "waveform"
        case .dictionary: return "character.book.closed"
        case .privacy: return "hand.raised"
        case .cost: return "chart.bar"
        case .advanced: return "slider.horizontal.3"
        }
    }

    @MainActor @ViewBuilder var page: some View {
        switch self {
        case .keys: KeysView()
        case .keyboard: KeyboardSetupView()
        case .dictation: DictationSettingsView()
        case .dictionary: DictionaryView()
        case .privacy: PrivacyView()
        case .cost: UsageView()
        case .advanced: AdvancedView()
        }
    }
}

struct SettingsView: View {
    @EnvironmentObject private var setup: SetupMonitor
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var selection: SettingsSection?
    @State private var hasKey = KeychainStore.hasModelKey

    var body: some View {
        ListDetailNavigation {
            List(selection: $selection) {
                Section { ForEach(SettingsSection.primary) { row($0) } }
                Section {
                    // AssemblyAI's prices mean nothing without an AssemblyAI key.
                    ForEach(SettingsSection.secondary.filter { $0 != .cost || hasKey }) { row($0) }
                } footer: {
                    VStack(spacing: Theme.Spacing.xs) {
                        Text(versionText)
                            .font(Theme.Fonts.caption())
                            .foregroundStyle(Theme.Colors.muted)
                        if CloudSync.isDisabledForTests {
                            Text("Sync off (test)")
                                .font(Theme.Fonts.caption())
                                .foregroundStyle(Theme.Colors.recording)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, Theme.Spacing.l)
                }
            }
            .listStyle(.insetGrouped)
            .groupedBackground()
            .navigationTitle("Settings")
            // As on Notes: a tab not shown yet misses a key added before its first visit.
            .onAppear { setup.refresh(); hasKey = KeychainStore.hasModelKey }
            .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
                if KeychainStore.affectsModelKey(note.object) { hasKey = KeychainStore.hasModelKey }
            }
        } detail: {
            if let selection {
                selection.page
            } else {
                DetailPlaceholder(systemImage: "gearshape", title: "No setting selected")
            }
        }
    }

    private var versionText: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
        return "Version \(version) (\(build))"
    }

    /// Beside its page (iPad) the open section's row is tinted; a custom row
    /// background hides the list's own selection, so the tint is drawn here.
    private func row(_ section: SettingsSection) -> some View {
        let open = sizeClass == .regular && selection == section
        return NavigationLink(value: section) {
            HStack(spacing: Theme.Spacing.m) {
                Image(systemName: section.icon)
                    .font(.system(size: 16, weight: .regular))
                    .foregroundStyle(open ? Theme.Colors.accent : Theme.Colors.inkSecondary)
                    .frame(width: 24)
                    .accessibilityHidden(true)
                Text(section.title).font(Theme.Fonts.body())
                    .foregroundStyle(open ? Theme.Colors.accent : Theme.Colors.ink)
                Spacer(minLength: Theme.Spacing.s)
                chip(for: section)
            }
        }
        .listRowBackground(open ? Theme.Colors.accentSoft : Theme.Colors.surface)
    }

    @ViewBuilder private func chip(for section: SettingsSection) -> some View {
        switch section {
        case .keys where !DictationRoute.isAvailable:
            StatusChip(text: "Set up", tone: .pending)
        case .keyboard where !setup.status.keyboardReady || !setup.status.micGranted:
            StatusChip(text: "Set up", tone: .pending)
        default:
            EmptyView()
        }
    }
}

struct DictationSettingsView: View {
    @EnvironmentObject private var session: VoiceSession
    private let settings = SettingsStore()
    @State private var customRules = SettingsStore().customWritingRules
    @State private var neutralVoice = SettingsStore().neutralVoice
    @State private var calendar = SettingsStore().calendarForMeetings && CalendarMeetings.isAuthorized
    private var calendarDenied: Bool { !calendar && CalendarMeetings.isDenied }
    @State private var microphone = MobileSettings.microphoneChoice
    @State private var language = SettingsStore().dictationLanguage
    @State private var provider = SettingsStore().cloudProvider
    @State private var geminiMode = SettingsStore().geminiConfig.dictation
    @State private var warmWindow = MobileSettings.warmWindow
    @State private var showsSessionActivity = MobileSettings.showsSessionActivity

    var body: some View {
        Form {
            Section {
                SearchablePicker("Keep mic on after dictating", selection: $warmWindow,
                                 options: MobileSettings.WarmWindow.allCases.map { SearchOption(value: $0, name: $0.label) })
                .onChange(of: warmWindow) { _, value in
                    MobileSettings.warmWindow = value
                    session.warmWindowChanged()
                }
            } footer: {
                Text("While the mic is on, the next keyboard tap starts right away. After that, the tap opens VoiceiQ for a moment.")
            }
            Section {
                Toggle(UIDevice.isPad ? "Show on the Lock Screen" : "Show in the Dynamic Island", isOn: $showsSessionActivity)
                    .onChange(of: showsSessionActivity) { _, value in
                        MobileSettings.showsSessionActivity = value
                        session.refreshActivity()
                    }
            } footer: {
                Text("Stop or cancel a dictation while the keyboard is closed. The text waits for the VoiceiQ keyboard: it is typed when you return to the field as you left it, and Paste last puts it anywhere else.")
            }
            Section {
                Picker("Microphone", selection: $microphone) {
                    ForEach(MobileSettings.MicrophoneChoice.allCases) { Text($0.label).tag($0) }
                }
                .onChange(of: microphone) { _, value in MobileSettings.microphoneChoice = value }
            } footer: {
                Text("Automatic uses a wired headset's mic, or the car's in CarPlay, and otherwise your \(UIDevice.current.localizedModel)'s, so AirPods keep playing in full quality. \(UIDevice.current.localizedModel) always uses its own mic. Bluetooth also uses AirPods and car kits, which switch to call-quality sound while you dictate.")
            }
            Section {
                Picker("Language", selection: $language) {
                    ForEach(DictationLanguage.all) { Text($0.name(for: provider)).tag($0) }
                }
                .onChange(of: language) { _, value in settings.setDictationLanguage(value) }
            } footer: {
                Text(DictationLanguage.footer(for: provider))
            }
            SpeechSourceSection(device: UIDevice.current.localizedModel) { SettingsSectionHeader($0) }
            Section {
                Toggle("Use calendar for notes", isOn: $calendar)
                    .onChange(of: calendar) { _, enabled in
                        Task { calendar = await CalendarMeetings.connect(enabled) }
                    }
            } footer: {
                Text(calendarDenied
                     ? "Calendar access is off. Turn it on in Settings → Privacy & Security → Calendars → VoiceiQ."
                     : "Notes take the title of the calendar event you're in and the spelling of its invitees' names, and your next meeting shows at the top of Notes. Only events' titles, times, invitees and call links are used.")
            }
            Section {
                Toggle("Neutral voice", isOn: $neutralVoice)
                    .onChange(of: neutralVoice) { _, enabled in settings.setNeutralVoice(enabled) }
            } footer: {
                Text("When writing is on, expand common English contractions and informal phrases, like “I’m gonna” to “I am going to”. Names and personal details stay in the text.")
            }
            Section {
                NavigationLink("Custom rules") { CustomRulesView(text: $customRules) }
            } footer: {
                Text("With your \(provider.displayName) key, \(provider == .gemini ? "Gemini Transcribe 1 transcribes each dictation when you stop, then Gemini 3.8 Flash" : "AssemblyAI transcribes each dictation as you speak, then a writing model on AssemblyAI") writes it by the built-in writing rules and yours: it takes out fillers and false starts, applies spoken corrections and lays the text out, keeping your words. If the writing step can't run, the transcript goes in tidied. Spelling follows your \(UIDevice.current.localizedModel)'s region.\(provider == .gemini && geminiMode == .smart ? " With Gemini dictation set to Transcription alone, Gemini dictations don't use these rules." : "")")
            }
            if UIDevice.isPad {
                Section {
                    HardwareKeyboardSteps()
                } header: { SettingsSectionHeader("Hardware keyboard") }
            } else {
                Section {
                    Text("Settings › Action Button › Controls › VoiceiQ Dictate. Press it to start dictating in any app and again to stop. It also works from Control Center.")
                        .font(Theme.Fonts.callout())
                        .foregroundStyle(Theme.Colors.ink)
                    Button("Open Action Button settings", action: openActionButtonSettings)
                        .buttonStyle(.compactPrimary)
                } header: { SettingsSectionHeader("Action button") }
            }
        }
        .settingsPage(title: "Dictation")
        // A change made elsewhere (another screen, a migration) must not
        // leave a stale toggle here.
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            switch note.object as? String {
            case SettingsStore.customWritingRulesKey: customRules = settings.customWritingRules
            // Settings from another device (SettingsSync).
            case "neutralVoice": neutralVoice = settings.neutralVoice
            case "dictationLanguage": language = settings.dictationLanguage
            case SettingsStore.cloudProviderKey: provider = settings.cloudProvider
            case "geminiDictationMode": geminiMode = settings.geminiConfig.dictation
            case "warmWindowSeconds": warmWindow = MobileSettings.warmWindow
            case "showsSessionActivity": showsSessionActivity = MobileSettings.showsSessionActivity
            default: break
            }
        }
    }
}

/// Settings › Action Button. There is no public URL for it; `App-prefs:` is
/// the Settings app's own scheme. When iOS refuses it, VoiceiQ's page in
/// Settings opens instead.
@MainActor private func openActionButtonSettings() {
    guard let url = URL(string: "App-prefs:ACTION_BUTTON") else { return }
    UIApplication.shared.open(url) { opened in
        if !opened, let fallback = URL(string: UIApplication.openSettingsURLString) {
            UIApplication.shared.open(fallback)
        }
    }
}

private struct CustomRulesView: View {
    @Binding var text: String

    var body: some View {
        Form {
            Section {
                TextEditor(text: $text)
                    .frame(minHeight: 320)
                    .font(Theme.Fonts.callout())
                    .scrollContentBackground(.hidden)
                    .padding(Theme.Spacing.s)
                    .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(Theme.Colors.surfaceNested))
                    .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).strokeBorder(Theme.Colors.hairline, lineWidth: 0.5))
            }
        }
        .settingsPage(title: "Custom Rules", keyboard: true)
        .onDisappear { SettingsStore().setCustomWritingRules(text) }
    }
}

struct PrivacyView: View {
    @State private var retentionDays = SettingsStore().audioRetentionDays
    @StateObject private var cloud = CloudProviderSelection()
    @State private var transcriptRetentionDays = SettingsStore().transcriptRetentionDays

    var body: some View {
        let provider = cloud.provider
        Form {
            Section {
                SearchablePicker("Keep audio recordings", selection: $retentionDays, options: [
                    SearchOption(value: -1, name: "Never"), SearchOption(value: 1, name: "24 hours"),
                    SearchOption(value: 7, name: "7 days"), SearchOption(value: 30, name: "30 days"),
                    SearchOption(value: 0, name: "Forever"),
                ])
                .onChange(of: retentionDays) { _, days in
                    SettingsStore().setAudioRetentionDays(days)
                    Task.detached(priority: .utility) { RetentionPolicy().purge() }
                }
                SearchablePicker("Keep dictations", selection: $transcriptRetentionDays, options: [
                    SearchOption(value: -1, name: "Never"), SearchOption(value: 1, name: "24 hours"),
                    SearchOption(value: 7, name: "7 days"), SearchOption(value: 30, name: "30 days"),
                    SearchOption(value: 365, name: "1 year"), SearchOption(value: 0, name: "Forever"),
                ])
                .onChange(of: transcriptRetentionDays) { _, days in
                    SettingsStore().setTranscriptRetentionDays(days)
                    Task.detached(priority: .utility) { RetentionPolicy().purge() }
                }
            }
            Section {
                LocalAudioPrivacyRow(provider: provider.displayName, cloudDescription: "\(provider.displayName), with your key")
                LabeledContent("Notes audio", value: "\(provider.displayName), with your key, for the transcript and notes")
                LabeledContent("Dictionary terms", value: "To \(provider.displayName), with your key, with each dictation and notes")
                LabeledContent("Dictionary", value: "Your iCloud, to sync")
                LabeledContent("History", value: "Your iCloud, to sync final text")
                LabeledContent("Notes", value: "Your iCloud, to sync, with speakers' voice prints; not the audio")
                LabeledContent("What you type", value: "Never")
            } header: { SettingsSectionHeader("What leaves your \(UIDevice.current.localizedModel)") }
            GranolaImportSection { SettingsSectionHeader("Import meetings") }
        }
        .settingsPage(title: "Privacy")
    }
}

/// A model download started on cellular data asks once, then runs on any network.
/// One alert owns the question at a time: the root's, unless a sheet that
/// carries its own is open (`inSheet`), which the root's can't present over.
/// When that sheet closes the root's takes the question back. An alert that
/// can't present (covered by a sheet without one) drops the question like a
/// Cancel, so the next Download tap asks again rather than staying stuck.
private struct CellularDownloadAlert: ViewModifier {
    let inSheet: Bool
    @ObservedObject private var cellularDownloads = CellularModelDownloads.shared
    @State private var id = UUID()

    /// Read live, so a dismissal reported after a sheet opened sees it.
    private var active: Bool { inSheet || cellularDownloads.sheetAlerts.isEmpty }

    func body(content: Content) -> some View {
        content.alert("Download on cellular data?", isPresented: Binding(
            get: { active && cellularDownloads.pending != nil },
            set: { if !$0, active { cellularDownloads.pending = nil } }
        ), presenting: active ? cellularDownloads.pending : nil) { store in
            Button("Download") { cellularDownloads.confirm(store) }
            Button("Cancel", role: .cancel) {}
        } message: { store in
            Text("\(store.displayName) is a \(ByteCountFormatter.string(fromByteCount: store.downloadBytes, countStyle: .file)) download, and you're on cellular data.")
        }
        // A set, so an unmatched appear or disappear can't leave the root's alert silenced.
        .onAppear { if inSheet { cellularDownloads.sheetAlerts.insert(id) } }
        .onDisappear { if inSheet { cellularDownloads.sheetAlerts.remove(id) } }
    }
}

extension View {
    /// `inSheet` for a sheet's content, which covers the root's alert.
    func cellularDownloadAlert(inSheet: Bool = false) -> some View {
        modifier(CellularDownloadAlert(inSheet: inSheet))
    }
}

/// Session log and the writing model, as in the Mac's Advanced pane. The
/// key is under Speech model.
struct AdvancedView: View {
    private let settings = SettingsStore()
    @State private var writingModel = SettingsStore().writingModelOverride ?? ""
    @State private var geminiWritingModel = SettingsStore().geminiWritingModelOverride ?? ""
    @State private var debugLog = DebugLog.isEnabled

    var body: some View {
        Form {
            Section {
                NavigationLink("Session log") { SessionLogView() }
            }
            Section {
                Toggle("Write a debug log", isOn: $debugLog)
                    .onChange(of: debugLog) { _, on in DebugLog.setEnabled(on) }
                NavigationLink("Debug log") { DebugLogView() }
            } footer: {
                Text("While this is on, VoiceiQ and its keyboard write down everything they do: dictation, transcription, meetings, settings changes, sync, network requests and errors. Share the file with a bug report. API keys and tokens are removed, and transcripts are never written. VoiceiQ keeps the last \(DebugLog.keepDays) days, up to \(DebugLog.maxTotalBytes / 1_000_000) MB, and deletes older entries on its own.")
            }
            Section {
                field("Writing model", text: $writingModel, prompt: AssemblyAIConfig.defaultWritingModel) { settings.setWritingModelOverride($0) }
            } header: { SettingsSectionHeader("AssemblyAI") } footer: {
                Text("The writing model on AssemblyAI's LLM Gateway writes each dictation's transcript by the writing rules, and writes notes and answers questions about them. Leave blank for the default.")
            }
            Section {
                field("Writing model", text: $geminiWritingModel, prompt: GeminiConfig.defaultWritingModel) { settings.setGeminiWritingModelOverride($0) }
            } header: { SettingsSectionHeader("Gemini") } footer: {
                Text("With Gemini as the cloud provider, this model writes each dictation by the writing rules, and writes notes and answers questions about them. Gemini Transcribe 1 always transcribes. Leave blank for the default.")
            }
        }
        .settingsPage(title: "Advanced", keyboard: true)
    }

    private func field(_ label: String, text: Binding<String>, prompt: String, save: @escaping (String?) -> Void) -> some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text(label).font(Theme.Fonts.caption()).foregroundStyle(Theme.Colors.muted)
            TextField("", text: text, prompt: Text(prompt))
                .textInputAutocapitalization(.never).autocorrectionDisabled().font(Theme.Fonts.code)
                .padding(Theme.Spacing.m)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.field).fill(Theme.Colors.surfaceNested))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field).strokeBorder(Theme.Colors.hairline, lineWidth: 0.5))
                .onChange(of: text.wrappedValue) { _, value in
                    let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                    save(trimmed.isEmpty ? nil : trimmed)
                }
        }
        .padding(.vertical, Theme.Spacing.xs)
    }
}

struct SettingsSectionHeader: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View { GroupLabel(text: text) }
}

extension View {
    func settingsPage(title: String, keyboard: Bool = false) -> some View {
        self
            .listStyle(.insetGrouped)
            .groupedBackground()
            .listRowBackground(Theme.Colors.surface)
            .font(Theme.Fonts.body())
            .tint(Theme.Colors.accent)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .modifier(SettingsKeyboardModifier(enabled: keyboard))
    }
}

private struct SettingsKeyboardModifier: ViewModifier {
    let enabled: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if enabled { content.keyboardDismissable() } else { content }
    }
}
