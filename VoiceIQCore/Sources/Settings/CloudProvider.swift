import Foundation

/// The cloud account that transcribes and writes dictations and meetings with
/// the user's own key. Each device picks its own, like the dictation source
/// (`SharedSetting.both`): a key on one device says nothing about consent on
/// another.
public enum CloudProvider: String, CaseIterable, Sendable, Identifiable {
    /// STT-3.7 (streaming while the user speaks, then pre-recorded), and the
    /// writing model on the LLM Gateway.
    case assemblyAI = "assemblyai"
    /// Gemini Transcribe 1 on the recording after key-up, and Gemini 3.8 Flash
    /// as the writing model. No realtime stream.
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .assemblyAI: return "AssemblyAI"
        case .gemini: return "Gemini"
        }
    }

    /// Who receives the data, for the consent sheet and Privacy.
    public var company: String {
        switch self {
        case .assemblyAI: return "AssemblyAI, Inc."
        case .gemini: return "Google LLC"
        }
    }

    public var keysURL: URL {
        switch self {
        case .assemblyAI: return URL(string: "https://www.assemblyai.com/dashboard/api-keys")!
        case .gemini: return URL(string: "https://aistudio.google.com/api-keys")!
        }
    }

    public var privacyURL: URL {
        switch self {
        case .assemblyAI: return URL(string: "https://www.assemblyai.com/legal/privacy-policy")!
        case .gemini: return URL(string: "https://ai.google.dev/gemini-api/terms")!
        }
    }

    var secret: KeychainStore.Secret {
        switch self {
        case .assemblyAI: return .assemblyAI
        case .gemini: return .gemini
        }
    }

    /// What this provider does differently, for Settings. Nil for AssemblyAI,
    /// which everything was built around.
    public var limits: String? {
        switch self {
        case .assemblyAI:
            return nil
        case .gemini:
            return "Gemini has no live transcript while you speak: the field shows the transcript as a draft once the recording is transcribed, a moment after you let go. It tells up to 8 voices apart in recordings of up to 15 minutes, so longer meetings go in shorter parts, linked by voice. In a meeting with more than 8 people, the least-heard voices may come back as new speakers to rename. It biases spelling toward your Dictionary terms. Free-tier keys let Google use what you send to improve its products; a billed key does not."
        }
    }
}

public extension SettingsStore {
    /// The provider this device uses. Unchosen, it is the one with a key in
    /// use, AssemblyAI when both or neither have one, so a device that had
    /// only AssemblyAI keeps it.
    var cloudProvider: CloudProvider {
        if let stored = Self.defaults.string(forKey: Self.cloudProviderKey).flatMap(CloudProvider.init(rawValue:)) {
            return stored
        }
        return KeychainStore.loadAPIKey(for: .assemblyAI) == nil && KeychainStore.loadAPIKey(for: .gemini) != nil
            ? .gemini : .assemblyAI
    }

    func setCloudProvider(_ provider: CloudProvider) {
        Self.set(provider.rawValue, forKey: Self.cloudProviderKey)
    }

    static let cloudProviderKey = "cloudProvider"

    /// The writing model for `provider`: AssemblyAI's from Settings ›
    /// Advanced, or Gemini's.
    func writingModel(for provider: CloudProvider) -> String {
        switch provider {
        case .assemblyAI: return assemblyAIConfig.writingModel
        case .gemini: return geminiConfig.writingModel
        }
    }

    var geminiConfig: GeminiConfig {
        var config = GeminiConfig()
        if let model = Self.defaults.string(forKey: "geminiWritingModelOverride"), !model.isEmpty {
            config.writingModel = model
        }
        config.dictation = Self.defaults.string(forKey: "geminiDictationMode").flatMap(GeminiDictationMode.init(rawValue:)) ?? .writer
        return config
    }

    var geminiWritingModelOverride: String? { Self.defaults.string(forKey: "geminiWritingModelOverride") }

    func setGeminiWritingModelOverride(_ model: String?) {
        Self.set(model, forKey: "geminiWritingModelOverride")
    }

    func setGeminiDictationMode(_ mode: GeminiDictationMode) {
        Self.set(mode.rawValue, forKey: "geminiDictationMode")
    }
}

/// How a Gemini dictation is written.
public enum GeminiDictationMode: String, CaseIterable, Sendable, Identifiable {
    /// Gemini Transcribe 1 transcribes word for word, and Gemini 3.8 Flash
    /// writes it by the writing rules, with the text around the cursor and
    /// the screen: the same writer step as AssemblyAI's.
    case writer
    /// Gemini Transcribe 1's Smart transcription alone: one request that
    /// drops fillers, applies spoken corrections ("Tuesday, no, Wednesday")
    /// and spoken edits ("delete the last sentence"), and formats lists,
    /// dates and numbers. Faster and cheaper, but without the writing rules,
    /// the field's text or screen context.
    case smart

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .writer: return "Writing rules (Gemini 3.8 Flash)"
        case .smart: return "Smart transcription only"
        }
    }
}
