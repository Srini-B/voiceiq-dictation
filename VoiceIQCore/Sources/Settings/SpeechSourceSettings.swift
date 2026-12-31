import Foundation
public extension SettingsStore {
    /// Device-local. Older builds stored "gemini" for any cloud writer and
    /// "onDevice" for a retired local writer. Never upgrade that to cloud.
    var dictationCleanupEnabled: Bool {
        switch Self.defaults.string(forKey: "cleanupSource") {
        case "none", "onDevice": return false
        default: return true
        }
    }

    func setDictationCleanupEnabled(_ enabled: Bool) {
        Self.set(enabled ? "gemini" : "none", forKey: "cleanupSource")
    }

    var smartGeminiDictation: Bool {
        dictationCleanupEnabled && geminiConfig.dictation == .smart
    }

    /// Nil hides the picker without changing the saved choice.
    var availableOutputScript: OutputScript? {
        let local = TinyASRChoice.current
        let codes = local?.selectedLanguages.keys.map { String($0.prefix(2)) } ?? [dictationLanguage.code].compactMap { $0 }
        let supported: Set<String> = ["ar", "bn", "el", "fa", "gu", "he", "hi", "ja", "kn", "ko",
                                      "ml", "mr", "pa", "ru", "ta", "te", "ur", "zh"]
        guard !supported.isDisjoint(with: codes) else { return nil }
        if local == nil, cloudProvider == .gemini, geminiConfig.dictation == .smart {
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

    var tidyStyle: TidyStyle {
        Self.defaults.string(forKey: "tidyStyle").flatMap(TidyStyle.init(rawValue:)) ?? .sentences
    }

    func setTidyStyle(_ style: TidyStyle) {
        Self.set(style.rawValue, forKey: "tidyStyle")
    }

}
