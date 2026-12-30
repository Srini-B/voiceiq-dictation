import Foundation
public extension SettingsStore {
    /// Nil hides the picker without changing the saved choice.
    var availableOutputScript: OutputScript? {
        let local = TinyASRChoice.current
        let code = local.map { String($0.language.prefix(2)) } ?? dictationLanguage.code
        guard let code, ["ar", "bn", "el", "fa", "gu", "he", "hi", "ja", "kn", "ko",
                         "ml", "mr", "pa", "ru", "ta", "te", "ur", "zh"].contains(code) else { return nil }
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
