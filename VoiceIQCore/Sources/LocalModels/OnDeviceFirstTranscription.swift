import AVFoundation
import Foundation
import VoiceIQSpeech

/// History's Retry and launch recovery: the saved recording goes to the
/// on-device model when the settings pick it and it is downloaded, then to
/// AssemblyAI's writing step; otherwise, or if the model fails, AssemblyAI
/// transcribes it. A live dictation
/// takes the same route through `DictationCoordinator`, which loads the model
/// while the user speaks.
public struct OnDeviceFirstTranscription: TranscriptionServicing {
    private let cloud: TranscriptionServicing
    private let makeSession: LocalSpeechSessionFactory

    public init(cloud: TranscriptionServicing, makeSession: @escaping LocalSpeechSessionFactory) {
        self.cloud = cloud
        self.makeSession = makeSession
    }

    public func transcribe(audioURL: URL, durationSeconds: Double, context: DictationContext) async throws -> TranscriptionResult {
        let frames = (try? AVAudioFile(forReading: audioURL))?.length ?? 0
        let makeSession = makeSession
        var start = LocalTranscriber.Start.unavailable
        if frames > 0 {
            start = await MainActor.run {
                LocalTranscriber.makeFromSettings(audioURL: audioURL, cloudOnColdLoad: false, makeSession: makeSession)
            }
        }
        return try await transcribe(audioURL: audioURL, durationSeconds: durationSeconds, frames: frames,
                                    context: context, start: start)
    }

    /// The route once the model is started, or not: a transcript goes to the
    /// writing step, an empty decode is an empty dictation, and only no
    /// transcript at all sends the audio to AssemblyAI.
    func transcribe(audioURL: URL, durationSeconds: Double, frames: Int64, context: DictationContext,
                    start: LocalTranscriber.Start) async throws -> TranscriptionResult {
        if let local = start.transcriber, var decoded = try await local.finish(framesWritten: frames) {
            decoded.rawTranscript = context.withoutStopPhrase(decoded.rawTranscript)
            decoded.cleanedTranscript = context.withoutStopPhrase(decoded.cleanedTranscript)
            return try await cloud.write(decoded, context: context)
        }
        try Task.checkCancellation()
        do {
            return try await cloud.transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context)
        } catch {
            var skipped = false
            if case .notEnoughMemory = start { skipped = true }
            throw LocalTranscriber.fallbackError(error, skippedForMemory: skipped)
        }
    }

    public func write(_ transcript: TranscriptionResult, context: DictationContext) async throws -> TranscriptionResult {
        try await cloud.write(transcript, context: context)
    }
}

public enum DictationRoute {
    @MainActor public static func affectsAvailability(_ key: String?) -> Bool {
        switch key {
        case "transcriptionSource", "onDeviceSpeechModel", LocalModelStore.readyKey: true
        default: KeychainStore.affectsModelKey(key)
        }
    }

    /// Something can transcribe a dictation: the selected provider's key, or the on-device
    /// model the settings pick, downloaded. Fully offline dictation needs no key.
    @MainActor public static var isAvailable: Bool {
        let settings = SettingsStore()
        return KeychainStore.hasModelKey
            || (settings.localTranscriptionEnabled && LocalModelStore.store(for: settings.localSpeechModel).state == .ready)
    }
}
