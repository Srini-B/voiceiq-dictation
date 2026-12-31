import SwiftUI
@MainActor
public struct SpeechSourceSection<Header: View>: View {
    private let device: String
    private let header: (String) -> Header
    private let settings = SettingsStore()
    @State private var outputScript = SettingsStore().availableOutputScript
    @State private var hasKey = KeychainStore.hasModelKey
    @State private var provider = SettingsStore().cloudProvider
    @State private var timing = CloudDictationMode.selected(for: SettingsStore().cloudProvider)
    @State private var fallbackNotes = SettingsStore().speechFallbackNotes
    @State private var language = SettingsStore().dictationLanguage
    @State private var geminiMode = SettingsStore().geminiConfig.dictation
    @State private var cleanup = SettingsStore().dictationCleanupEnabled
    @State private var tidyStyle = SettingsStore().tidyStyle
    @State private var local = TinyASRChoice.current
    @ObservedObject private var diarizer = LocalModelStore.speakerDiarizer

    /// `device` names this device in the footer ("Mac", "iPhone"); `header`
    /// draws each section's title.
    public init(device: String, @ViewBuilder header: @escaping (String) -> Header) {
        self.device = device
        self.header = header
    }

    public var body: some View {
        Section {
            Toggle(local?.meetings == true ? "Use TinyASR for dictation and meetings" : "Use TinyASR for dictation", isOn: Binding(get: { local != nil }, set: { enabled in
                local = enabled ? TinyASRChoice.initial : nil
            }))
            if let selected = local {
                // SwiftUI can read a departing toggle after the parent switch clears local.
                let choice = Binding(get: { local ?? selected }, set: { value in
                    if local != nil { local = value }
                })
                TinyASRLanguages(choice: choice)
                Toggle("Transcribe as I speak", isOn: choice.live)
                if LocalModelSupport.isAvailable {
                    Toggle("Also transcribe meetings on device", isOn: choice.meetings)
                }
            } else {
                ForEach(TinyASRPack.packs, id: \.name) { pack in
                    LocalModelRow(store: pack.store, offered: false)
                }
            }
        } header: {
            header("On this \(device)")
        } footer: {
            Text("TinyASR keeps the audio it transcribes on this device.")
                .foregroundStyle(VQ.Colors.muted)
        }
        .onChange(of: local) { _, value in TinyASRChoice.select(value) }

        Section {
            Toggle("Writer cleanup for dictation", isOn: Binding(get: { cleanup }, set: {
                cleanup = $0
                settings.setDictationCleanupEnabled($0)
            }))
        } footer: {
            Group {
                if !cleanup {
                    Text("VoiceiQ keeps the transcribed words and applies your Dictionary. This setting affects only dictation on this device.")
                } else if local == nil && provider == .gemini && geminiMode == .smart {
                    Text("Gemini cleans up speech during transcription. Choose With writing rules below to use Writer.")
                } else {
                    Text("With an approved key, Writer sends your transcript and enabled context to \(provider.displayName) for cleanup, even with TinyASR.")
                }
            }
            .foregroundStyle(VQ.Colors.muted)
        }

        Section {
            Picker("Cloud provider", selection: Binding(get: { provider }, set: {
                provider = $0
                timing = .selected(for: $0)
                settings.setCloudProvider($0)
                outputScript = settings.availableOutputScript
            })) {
                ForEach(CloudProvider.allCases) { Text($0.displayName).tag($0) }
            }
            .sourcePickerStyle()
            if local == nil {
                Picker("Transcription", selection: Binding(get: { timing }, set: {
                    timing = $0
                    timing.save(for: provider)
                })) {
                    Text("Standard").tag(CloudDictationMode.standard)
                    Text("Live").tag(CloudDictationMode.live)
                }
                .sourcePickerStyle()
                if provider == .gemini && cleanup {
                    Picker("Gemini dictation", selection: Binding(get: { geminiMode }, set: {
                        geminiMode = $0
                        settings.setGeminiDictationMode($0)
                        outputScript = settings.availableOutputScript
                    })) {
                        ForEach(GeminiDictationMode.allCases) { Text($0.displayName).tag($0) }
                    }
                    .sourcePickerStyle()
                }
            }
        } header: {
            header("Cloud")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if local == nil {
                    Text("iCloud syncs your provider and Live or Standard choice for each provider.")
                    ForEach(fallbackNotes, id: \.self) { Text($0) }
                    if hasKey {
                        if timing == .live && !timing.streams(provider, language: language) {
                            Text("AssemblyAI uploads as you speak but transcribes only after you stop. For live transcription, choose an STT-3.7 language such as English.")
                        } else if timing == .live {
                            Text("Live transcribes as you speak. It can be faster but may miss words. If the stream fails or is incomplete, VoiceiQ sends the recording and \(provider.displayName) may charge for both transcriptions.")
                            if provider == .gemini {
                                Text("Gemini Transcribe Live 1 listens for up to 10 minutes. The recording continues after that.")
                            }
                        } else {
                            Text("Standard sends the full recording to \(provider.displayName) only after you stop. Choose it for better accuracy.")
                        }
                    }
                    ForEach(providerNote, id: \.self) { Text($0) }
                } else {
                    if local?.meetings == true {
                        Text("Meetings also need the speaker model below. Notes and chat send text to \(provider.displayName). Turning off TinyASR returns new recordings to the cloud.")
                    } else {
                        Text("\(provider.displayName) handles meeting audio, notes and chat. TinyASR uses its own language setting on this device.")
                    }
                }
            }
            .foregroundStyle(VQ.Colors.muted)
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            switch note.object as? String {
            case CloudDictationMode.key(for: provider): timing = .selected(for: provider)
            case let key where KeychainStore.affectsModelKey(key):
                hasKey = KeychainStore.hasModelKey
                provider = settings.cloudProvider
                timing = .selected(for: provider)
            case "geminiDictationMode": geminiMode = settings.geminiConfig.dictation
            case "cleanupSource": cleanup = settings.dictationCleanupEnabled
            case "tidyStyle": tidyStyle = settings.tidyStyle
            case "dictationLanguage": language = settings.dictationLanguage
            case TinyASRChoice.key: local = TinyASRChoice.current
            case "outputScript": break
            default: return
            }
            fallbackNotes = settings.speechFallbackNotes
            outputScript = settings.availableOutputScript
        }

        if cleanup, hasKey, let script = outputScript {
            Section {
                Picker("Output script", selection: Binding(get: { outputScript ?? script }, set: {
                    outputScript = $0
                    settings.setOutputScript($0)
                })) {
                    Text("Native script").tag(OutputScript.native)
                    Text("Roman letters").tag(OutputScript.roman)
                }
                .sourcePickerStyle()
            } header: {
                header("Speech")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if outputScript == .roman {
                        Text("The writing model spells words in Roman letters the way people text them, without translating them.")
                    }
                }
                .foregroundStyle(VQ.Colors.muted)
            }
        }

        Section {
            Picker("Tidy style", selection: Binding(get: { tidyStyle }, set: {
                tidyStyle = $0
                settings.setTidyStyle($0)
            })) {
                ForEach(TidyStyle.allCases) { Text($0.displayName).tag($0) }
            }
        } header: {
            header("If the writer is unavailable")
        } footer: {
            Text(tidyStyle.summary)
                .foregroundStyle(VQ.Colors.muted)
        }
        .disabled(!cleanup)

        if LocalModelSupport.isAvailable {
            if LocalModelRow.isVisible(diarizer.state, offered: local?.meetings == true) {
                Section {
                    LocalModelRow(store: diarizer, offered: local?.meetings == true)
                } header: {
                    header("Meeting speakers")
                } footer: {
                    Text(Self.meetingSpeakersNote(device: device))
                        .foregroundStyle(VQ.Colors.muted)
                }
            }
        }
    }

    /// What the speaker model does and when it downloads: an iPhone records
    /// rooms, not calls, and asks before a download on cellular data.
    static func meetingSpeakersNote(device: String) -> String {
        #if os(iOS)
        let heard = "Tells the people in a recording apart and knows their voices again, on this \(device)."
        let download = "It downloads when a meeting first needs it, after asking if you're on cellular data."
        #else
        let heard = "Tells the people in a call or a room apart and knows their voices again, on this \(device)."
        let download = "It downloads when a meeting first needs it."
        #endif
        return "\(heard) \(download) Voice prints stay with their meeting and sync with it to your iCloud. To forget a voice, delete its meeting, or every turn that speaker said."
    }

    /// Which key the provider uses, what Gemini's dictation mode does, and
    /// what Gemini does differently, a paragraph each.
    private var providerNote: [String] {
        #if os(macOS)
        let keys = "Settings → Advanced"
        #else
        let keys = "Settings › Provider keys"
        #endif
        guard hasKey else {
            return ["To use \(provider.displayName) here, add or approve its key in \(keys)."]
        }
        switch provider {
        case .assemblyAI:
            return ["Cloud dictation, meetings and notes use your AssemblyAI account."]
        case .gemini:
            let mode = geminiMode == .writer
                ? "With writing rules: Gemini 3.8 Flash applies your writing rules to the transcript in a separate request."
                : "Transcription alone: Gemini drops fillers, applies spoken corrections and formats lists and numbers. Writing rules, the text around the cursor and screen context aren't used, and it costs less."
            return ["Cloud dictation, meetings and notes use your Gemini account.",
                    cleanup ? mode : nil, CloudProvider.gemini.limits].compactMap { $0 }
        }
    }
}

private struct TinyASRLanguages: View {
    @Binding var choice: TinyASRChoice
    @State private var showDownloads = false

    var body: some View {
        let selected = choice.selectedLanguages
        let codes = TinyASRPack.codes.filter { selected[$0] != nil }
        let needed = Set(selected.values)
        let summary = codes.map(TinyASRPack.label).joined(separator: ", ")
        let options = ForEach(TinyASRPack.codes, id: \.self) { code in
            Toggle(TinyASRPack.label(code), isOn: Binding(get: { selected[code] != nil }, set: {
                choice.choose(code, enabled: $0)
            }))
            .disabled(codes.count == 1 && selected[code] != nil)
        }
        #if os(macOS)
        let picker = Menu { options } label: {
            Text(summary).lineLimit(1).truncationMode(.tail)
        }
        .accessibilityLabel("Languages")
        .accessibilityValue(summary)
        .help(summary)
        HStack {
            Text("Languages").fixedSize().accessibilityHidden(true)
            Spacer(minLength: 8)
            ViewThatFits(in: .horizontal) {
                picker.fixedSize()
                picker
            }
        }
        #else
        Menu { options } label: {
            LabeledContent("Languages", value: summary)
        }
        #endif
        if codes.count > 1 {
            Toggle("Switch languages after pauses", isOn: Binding(get: { choice.switches }, set: { choice.switching = $0 }))
            Text(choice.switches ? "VoiceiQ listens for a language change after a pause. It can miss switches within a sentence." : "VoiceiQ detects one of your languages for the whole recording.")
                .font(.footnote).foregroundStyle(VQ.Colors.muted)
        }
        DisclosureGroup("Downloads (\(needed.count) required)", isExpanded: $showDownloads) {
            ForEach(TinyASRPack.packs, id: \.name) { pack in
                LocalModelRow(store: pack.store, offered: needed.contains(pack.name))
            }
        }
        .onAppear { showDownloads = !choice.ready }
        .onChange(of: needed) { _, _ in showDownloads = true }
    }
}

extension SettingsStore {
    var speechFallbackNotes: [String] {
        let provider = cloudProvider
        var notes: [String] = []
        if let saved = Self.defaults.string(forKey: Self.cloudProviderKey), saved != provider.rawValue {
            notes.append("This version doesn't support your saved provider. The cloud provider here is \(provider.displayName).")
        }
        if let mode = Self.defaults.string(forKey: CloudDictationMode.key(for: provider)),
           CloudDictationMode(rawValue: mode) == nil {
            notes.append("This version doesn't support your saved transcription mode. It uses Standard here.")
        }
        return notes
    }
}
extension View {
    /// Segmented on the Mac, where the label shows beside it. iOS drops a
    /// segmented picker's label, so there it is a menu row that names itself.
    func sourcePickerStyle() -> some View {
        #if os(iOS)
        pickerStyle(.menu)
        #else
        pickerStyle(.segmented)
        #endif
    }
}
