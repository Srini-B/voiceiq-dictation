import Foundation
import VoiceIQSpeech

/// Who turns dictation into text: the cloud provider Settings picks
/// (`CloudProvider`; the default with its key stored) or a Cohere Transcribe
/// model on this device (the default without one). The cloud's raw value is
/// "gemini", the provider builds before 0.8.0 stored, so the choice carries over.
public enum TranscriptionSource: String, CaseIterable, Sendable, Identifiable {
    case cloud = "gemini"
    case onDevice

    public var id: String { rawValue }

    public func displayName(for provider: CloudProvider) -> String {
        switch self {
        case .cloud: return provider.displayName
        case .onDevice: return "On device"
        }
    }
}

/// Who applies the writing rules to a dictation: the cloud provider's
/// writing model, or nobody, so an on-device transcript never leaves the
/// device. With Off, a dictation is tidied on the device (`TidyStyle`). The
/// raw value "gemini" is what builds before 0.8.0 stored.
public enum CleanupSource: String, CaseIterable, Sendable, Identifiable {
    case cloud = "gemini"
    case none

    public var id: String { rawValue }

    public func displayName(for provider: CloudProvider) -> String {
        switch self {
        case .cloud: return provider.displayName
        case .none: return "Off"
        }
    }
}

public extension SettingsStore {
    /// Nil hides the picker without changing the saved choice.
    var availableOutputScript: OutputScript? {
        availableOutputScript(hasModelKey: KeychainStore.hasModelKey)
    }

    internal func availableOutputScript(hasModelKey: @autoclosure () -> Bool) -> OutputScript? {
        let local = localTranscriptionEnabled
        let code = local ? localSpeechLanguage.cohereCode : dictationLanguage.code
        guard let code, ["ar", "bn", "el", "fa", "gu", "he", "hi", "ja", "kn", "ko",
                         "ml", "mr", "pa", "ru", "ta", "te", "ur", "zh"].contains(code) else { return nil }
        if local {
            guard cleanupSource == .cloud, hasModelKey() else { return nil }
        } else if cloudProvider == .gemini, geminiConfig.dictation == .smart {
            return nil
        }
        return outputScript
    }

    var outputScript: OutputScript {
        Self.defaults.string(forKey: "outputScript").flatMap(OutputScript.init(rawValue:)) ?? .native
    }

    func setOutputScript(_ script: OutputScript) {
        Self.set(script.rawValue, forKey: "outputScript")
    }

    /// Who transcribes dictation. On a device without local models it reads
    /// as AssemblyAI.
    var dictationSource: TranscriptionSource { source(forKey: "transcriptionSource") }

    func setDictationSource(_ source: TranscriptionSource) {
        Self.set(source.rawValue, forKey: "transcriptionSource")
    }

    var localTranscriptionEnabled: Bool { dictationSource == .onDevice }

    /// Who applies the writing rules to a dictation. Unchosen, AssemblyAI
    /// with a key in use and Off without one, as `dictationSource`, so a
    /// no-key install never reads as sending text. "onDevice", stored by
    /// 0.7.15 and earlier for the retired on-device writer, reads as Off, so
    /// a local-only choice never turns into a cloud call.
    var cleanupSource: CleanupSource {
        switch Self.defaults.string(forKey: "cleanupSource") {
        case "onDevice": return .none
        case let stored: return stored.flatMap(CleanupSource.init(rawValue:)) ?? (KeychainStore.hasModelKey ? .cloud : CleanupSource.none)
        }
    }

    func setCleanupSource(_ source: CleanupSource) {
        Self.set(source.rawValue, forKey: "cleanupSource")
    }

    /// How an on-device dictation is tidied while writing is Off.
    var tidyStyle: TidyStyle {
        Self.defaults.string(forKey: "tidyStyle").flatMap(TidyStyle.init(rawValue:)) ?? .sentences
    }

    func setTidyStyle(_ style: TidyStyle) {
        Self.set(style.rawValue, forKey: "tidyStyle")
    }

    /// The on-device model to download and use. An unknown value (a model
    /// earlier builds offered), or one this device does not offer (the full
    /// model on an iPhone), reads as the model suggested for this device.
    var localSpeechModel: LocalSpeechModel {
        let stored = Self.defaults.string(forKey: "onDeviceSpeechModel").flatMap(LocalSpeechModel.init(rawValue:))
        guard let stored, LocalSpeechModel.available.contains(stored) else { return LocalSpeechModel.suggested }
        return stored
    }

    func setLocalSpeechModel(_ model: LocalSpeechModel) {
        guard model != localSpeechModel else { return }
        Self.set(model.rawValue, forKey: "onDeviceSpeechModel")
    }

    /// The language the on-device model transcribes. A stored code the
    /// selected model lacks (Swedish, kept from an earlier model) reads as English,
    /// and comes back when that model is picked again.
    var localSpeechLanguage: LocalSpeechLanguage {
        localSpeechModel.language(code: localSpeechLanguageCode)
    }

    /// The stored code as chosen, which the selected model may not offer.
    var localSpeechLanguageCode: String? {
        Self.defaults.string(forKey: "onDeviceSpeechLanguage")
    }

    func setLocalSpeechLanguage(_ code: String) {
        Self.set(code, forKey: "onDeviceSpeechLanguage")
    }

    /// Unchosen, it is AssemblyAI with a key stored and on device without
    /// one, so VoiceiQ dictates with no key. A choice the user made stays.
    private func source(forKey key: String) -> TranscriptionSource {
        guard LocalModelSupport.isAvailable else { return .cloud }
        return Self.defaults.string(forKey: key).flatMap(TranscriptionSource.init(rawValue:))
            ?? (KeychainStore.hasModelKey ? .cloud : .onDevice)
    }
}
