import SwiftUI
import VoiceIQSpeech

/// The cloud provider (AssemblyAI or Gemini, with Gemini's writing mode and
/// what it lacks), then the cloud or this device for dictation (meetings
/// always use the cloud), then the cloud or Off for the writing step of an
/// on-device dictation, with how an unwritten dictation is tidied, then the
/// on-device models grouped by their job: transcription and meeting speakers.
/// Shared by the macOS and iOS settings.
///
/// A group shows while its choice is On device. Otherwise it shows only while
/// one of its models is on disk or downloading, so it can still be deleted
/// or cancelled.
@MainActor
public struct SpeechSourceSection<Header: View>: View {
    private let device: String
    private let header: (String) -> Header
    private let settings = SettingsStore()
    @State private var dictationSource = SettingsStore().dictationSource
    @State private var cleanupSource = SettingsStore().cleanupSource
    @State private var outputScript = SettingsStore().availableOutputScript
    @State private var tidyStyle = SettingsStore().tidyStyle
    @State private var localModel = SettingsStore().localSpeechModel
    @State private var hasKey = KeychainStore.hasModelKey
    @State private var provider = SettingsStore().cloudProvider
    @State private var timing = CloudDictationMode.selected(for: SettingsStore().cloudProvider)
    @State private var fallbackNotes = SettingsStore().speechFallbackNotes
    @State private var language = SettingsStore().dictationLanguage
    @State private var geminiMode = SettingsStore().geminiConfig.dictation
    @ObservedObject private var nano = LocalModelStore.store(for: .cohereTranscribe2Nano)
    @ObservedObject private var full = LocalModelStore.store(for: .cohereTranscribe2)
    @ObservedObject private var diarizer = LocalModelStore.speakerDiarizer

    /// `device` names this device in the footer ("Mac", "iPhone"); `header`
    /// draws each section's title.
    public init(device: String, @ViewBuilder header: @escaping (String) -> Header) {
        self.device = device
        self.header = header
    }

    public var body: some View {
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
            if dictationSource == .cloud {
                Picker("Transcription", selection: Binding(get: { timing }, set: {
                    timing = $0
                    timing.save(for: provider)
                })) {
                    Text("Standard").tag(CloudDictationMode.standard)
                    Text("Live").tag(CloudDictationMode.live)
                }
                .sourcePickerStyle()
            }
            if provider == .gemini {
                Picker("Gemini dictation", selection: Binding(get: { geminiMode }, set: {
                    geminiMode = $0
                    settings.setGeminiDictationMode($0)
                    outputScript = settings.availableOutputScript
                })) {
                    ForEach(GeminiDictationMode.allCases) { Text($0.displayName).tag($0) }
                }
                .sourcePickerStyle()
            }
        } header: {
            header("Cloud")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("iCloud syncs your provider, dictation source and Live or Standard choice for each provider.")
                ForEach(fallbackNotes, id: \.self) { Text($0) }
                if dictationSource == .cloud && hasKey {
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
            }
            .foregroundStyle(VQ.Colors.muted)
        }

        Section {
            // Saved only on a user change, not when a setting reads differently.
            TranscriptionSourcePicker("Dictation", provider: provider, selection: Binding(get: { dictationSource }, set: {
                dictationSource = $0
                settings.setDictationSource($0)
                outputScript = settings.availableOutputScript
            }))
            if anyOnDevice {
                Picker("Writing rules", selection: Binding(get: { cleanupSource }, set: {
                    cleanupSource = $0
                    settings.setCleanupSource($0)
                    outputScript = settings.availableOutputScript
                })) {
                    ForEach(CleanupSource.allCases) { Text($0.displayName(for: provider)).tag($0) }
                }
                .sourcePickerStyle()
            }
            if hasKey, let script = outputScript {
                Picker("Output script", selection: Binding(get: { outputScript ?? script }, set: {
                    outputScript = $0
                    settings.setOutputScript($0)
                })) {
                    Text("Native script").tag(OutputScript.native)
                    Text("Roman letters").tag(OutputScript.roman)
                }
                .sourcePickerStyle()
            }
            if tidies {
                Picker("Tidy dictation", selection: Binding(get: { tidyStyle }, set: {
                    tidyStyle = $0
                    settings.setTidyStyle($0)
                })) {
                    ForEach(TidyStyle.allCases) { Text($0.displayName).tag($0) }
                }
                .sourcePickerStyle()
            }
        } header: {
            header("Speech")
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if hasKey && outputScript == .roman {
                    Text("The writing model spells words in Roman letters the way people text them, without translating them.")
                }
                if !LocalModelSupport.isAvailable {
                    Text(LocalModelSupport.requirement)
                } else if anyOnDevice {
                    Text(cleanupNote)
                }
            }
            .foregroundStyle(VQ.Colors.muted)
        }
        .onChange(of: localModel) { _, model in
            settings.setLocalSpeechModel(model)
            outputScript = settings.availableOutputScript
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            switch note.object as? String {
            // An unchosen source follows whether a key is stored.
            case "transcriptionSource": dictationSource = settings.dictationSource
            case CloudDictationMode.key(for: provider): timing = .selected(for: provider)
            case let key where KeychainStore.affectsModelKey(key):
                // Unchosen sources follow whether a key is in use.
                dictationSource = settings.dictationSource
                cleanupSource = settings.cleanupSource
                hasKey = KeychainStore.hasModelKey
                provider = settings.cloudProvider
                timing = .selected(for: provider)
            case "geminiDictationMode": geminiMode = settings.geminiConfig.dictation
            case "cleanupSource": cleanupSource = settings.cleanupSource
            case "dictationLanguage": language = settings.dictationLanguage
            case "outputScript", "onDeviceSpeechLanguage": break
            case "tidyStyle": tidyStyle = settings.tidyStyle
            case "onDeviceSpeechModel": localModel = settings.localSpeechModel
            default: return
            }
            fallbackNotes = settings.speechFallbackNotes
            outputScript = settings.availableOutputScript
        }

        if LocalModelSupport.isAvailable {
            if shows(speechModels, offered: anyOnDevice) {
                Section {
                    LocalModelControls(localEnabled: dictationLocal, selection: $localModel)
                } header: {
                    header("On-device transcription")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(dictationLocal ? "Dictation uses the checked model, in the language picked under it."
                                            : "Not used while Dictation is set to \(provider.displayName).")
                        LocalModelFooter(localEnabled: dictationLocal, selection: localModel, hasKey: hasKey, provider: provider)
                    }
                    .foregroundStyle(VQ.Colors.muted)
                }
            }
            if shows([diarizer], offered: false) {
                Section {
                    LocalModelRow(store: diarizer, offered: false, selection: nil)
                } header: {
                    header("Meeting speakers")
                } footer: {
                    Text(Self.meetingSpeakersNote(device: device))
                        .foregroundStyle(VQ.Colors.muted)
                }
            }
        }
    }

    private var dictationLocal: Bool { dictationSource == .onDevice || (!hasKey && LocalModelSupport.isAvailable) }
    private var anyOnDevice: Bool { dictationLocal }
    /// An on-device dictation goes in without a writing step, so it is tidied.
    /// Without a key a cloud choice is tidied too.
    private var tidies: Bool { dictationLocal && (cleanupSource == .none || !hasKey) }

    private var speechModels: [LocalModelStore] { LocalSpeechModel.available.map(LocalModelStore.store(for:)) }

    /// Whether any of `stores` has a row: offered, or with something on disk
    /// or in transit.
    private func shows(_ stores: [LocalModelStore], offered: Bool) -> Bool {
        stores.contains { LocalModelRow.isVisible($0.state, offered: offered) }
    }

    private var cleanupNote: String {
        switch cleanupSource {
        case .cloud:
            guard hasKey else {
                return "\(provider.displayName) needs your own \(provider.displayName) key to apply writing rules. Without one, nothing is sent and dictations are tidied on this \(device)."
            }
            return "On-device transcripts go to \(provider.displayName) as text, never as audio, to be written by your writing rules. If \(provider.displayName) can't be reached, a dictation goes in as transcribed."
        case .none:
            let marks = tidyStyle == .asSpoken ? "" : " Say \"new line\" or \"comma\" for the mark."
            let dictation = dictationLocal
                ? " Dictations are tidied on this \(device) with your Dictionary's replacements. \(tidyStyle.summary)\(marks)"
                : ""
            // Without a key a failed on-device dictation stays in History instead.
            let fallback = hasKey ? " If the on-device model is missing or fails, \(provider.displayName) transcribes the recording." : ""
            return "No writing step.\(dictation)\(fallback)"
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
        let keys = "Settings › Speech model"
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
            // On device, the Speech section's Writing rules row decides instead.
            let scope = dictationLocal ? " This applies when Gemini transcribes; on-device dictations follow Writing rules below." : ""
            return ["Cloud dictation, meetings and notes use your Gemini account.",
                    mode + scope, CloudProvider.gemini.limits ?? ""]
        }
    }
}

extension SettingsStore {
    var speechFallbackNotes: [String] {
        let provider = cloudProvider
        let hasKey = KeychainStore.hasModelKey
        var notes: [String] = []
        if let saved = Self.defaults.string(forKey: Self.cloudProviderKey), saved != provider.rawValue {
            notes.append("This version doesn't support your saved provider. The cloud provider here is \(provider.displayName).")
        }
        if let source = Self.defaults.string(forKey: "transcriptionSource"), source != dictationSource.rawValue {
            notes.append("Your saved dictation source isn't available here.")
            if hasKey {
                notes.append("\(provider.displayName) transcribes instead.")
            } else if !LocalModelSupport.isAvailable {
                notes.append("Dictation needs a usable key.")
            }
        }
        if !hasKey && LocalModelSupport.isAvailable {
            notes.append("Without an approved \(provider.displayName) key, dictation uses the on-device model when downloaded.")
        }
        if dictationSource == .cloud, let mode = Self.defaults.string(forKey: CloudDictationMode.key(for: provider)),
           CloudDictationMode(rawValue: mode) == nil {
            notes.append("This version doesn't support your saved transcription mode. It uses Standard here.")
        }
        return notes
    }
}
