import Foundation
import NaturalLanguage

/// An on-device speech model the user can download and select. The raw value
/// is the stored `onDeviceSpeechModel` setting. Values stored by earlier
/// builds (`parakeet`, `fluidSpeechPro`, `nemotron`) no longer parse, so they
/// read as `suggested` for this device.
public enum LocalSpeechModel: String, CaseIterable, Codable, Sendable {
    /// Cohere Transcribe 2 Nano: 450M parameters, 530 MB, about 50 MB resident.
    case cohereTranscribe2Nano
    /// Cohere Transcribe 2: 2B parameters, 4.3 GB, about 4.2 GB resident.
    case cohereTranscribe2

    /// The models this device offers. The Mac offers both. iPhone and iPad
    /// offer only Nano: the full model's 4.2 GB resident footprint is past
    /// what an iOS app can count on keeping.
    public static var available: [LocalSpeechModel] {
        #if os(iOS)
        return [.cohereTranscribe2Nano]
        #else
        return allCases
        #endif
    }

    /// The model this device starts with until the user picks one.
    public static var suggested: LocalSpeechModel {
        #if os(iOS)
        return .cohereTranscribe2Nano
        #else
        return suggested(physicalMemory: ProcessInfo.processInfo.physicalMemory)
        #endif
    }

    /// The model for a Mac with `physicalMemory` bytes: the full model from
    /// 32 GB, Nano below. On a 16 GB M2 the full model's 4.2 GB resident set
    /// pushed the Mac into swap for a 0.1-point English WER gain over Nano
    /// (80 hard-audio clips, 2026-12-08).
    public static func suggested(physicalMemory: UInt64) -> LocalSpeechModel {
        physicalMemory >= 31 << 30 ? .cohereTranscribe2 : .cohereTranscribe2Nano
    }

    public var displayName: String {
        switch self {
        case .cohereTranscribe2Nano: return "Cohere Transcribe 2 Nano"
        case .cohereTranscribe2: return "Cohere Transcribe 2"
        }
    }

    /// The languages dictation with this model transcribes, offered in
    /// Settings under the selected model. Both sizes share Cohere's 14.
    public var languages: [LocalSpeechLanguage] { LocalSpeechLanguage.cohereTranscribe2 }

    /// The stored choice when this model has it, else English.
    public func language(code: String?) -> LocalSpeechLanguage {
        languages.first { $0.code == code } ?? languages.first { $0.code == "en-US" } ?? languages[0]
    }

    /// Recorded with each transcript and in usage tracking.
    public var modelID: String {
        switch self {
        case .cohereTranscribe2Nano: return "cohere-transcribe-2-nano-local"
        case .cohereTranscribe2: return "cohere-transcribe-2-local"
        }
    }
}

/// A language an on-device model transcribes. `code` is the locale the
/// decoder is prompted with.
public struct LocalSpeechLanguage: Hashable, Sendable {
    public let code: String
    public let name: String

    public init(code: String, name: String) {
        self.code = code
        self.name = name
    }

    /// Number formatting applies only here.
    public var isEnglish: Bool { code.hasPrefix("en") }

    /// Cohere works out the language of each dictation itself.
    public static let detect = LocalSpeechLanguage(code: "auto", name: "Detect")

    /// The language a transcript heard with Detect reads as ("en"), among
    /// Cohere's, or nil when it can't tell. The model says nothing about
    /// the language it heard, so English number formatting and the
    /// English tidy-up rules follow this.
    public static func detected(in text: String) -> String? {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = cohereLanguages.map { $0.cohereCode == "zh" ? .simplifiedChinese : NLLanguage(rawValue: $0.cohereCode) }
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first, best.value >= 0.5 else { return nil }
        return String(best.key.rawValue.prefix(2))
    }

    /// The two-letter code Cohere's prompt names the language with.
    public var cohereCode: String { String(code.prefix(2)) }

    /// Cohere Transcribe 2's languages, after Detect. The decoder is told
    /// the chosen one, or none for Detect. MEASURED 2026-12-08 on 80
    /// hard-audio clips: Detect left Nano's English WER at 7.5% and the full
    /// model's at 7.1%, as with English chosen; on clips under 4 s Cohere
    /// says naming the language is safer, so English stays the default.
    static let cohereTranscribe2: [LocalSpeechLanguage] = [detect] + [
        ("ar-SA", "Arabic"), ("zh-CN", "Chinese"), ("nl-NL", "Dutch"), ("en-US", "English"),
        ("fr-FR", "French"), ("de-DE", "German"), ("el-GR", "Greek"), ("it-IT", "Italian"),
        ("ja-JP", "Japanese"), ("ko-KR", "Korean"), ("pl-PL", "Polish"), ("pt-PT", "Portuguese"),
        ("es-ES", "Spanish"), ("vi-VN", "Vietnamese"),
    ].map { LocalSpeechLanguage(code: $0.0, name: $0.1) }
    static let cohereLanguages = cohereTranscribe2.filter { $0 != detect }
}
