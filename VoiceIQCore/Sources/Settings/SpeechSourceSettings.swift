import Foundation
public extension SettingsStore {
    /// Nil hides the picker without changing the saved choice.
    var availableOutputScript: OutputScript? {
        cloudProvider == .gemini && geminiConfig.dictation == .smart ? nil : outputScript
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
