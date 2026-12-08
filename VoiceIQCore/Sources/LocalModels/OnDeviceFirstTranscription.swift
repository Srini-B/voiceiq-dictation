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
        if let local = start.transcriber, let decoded = await local.finish(framesWritten: frames) {
            return try await cloud.write(decoded, context: context)
        }
        try Task.checkCancellation()
        do {
            return try await cloud.transcribe(audioURL: audioURL, durationSeconds: durationSeconds, context: context)
        } catch TranscriptionError.auth where !KeychainStore.hasModelKey {
            // No key to fall back on: say it was memory, not a missing key.
            if case .notEnoughMemory = start { throw TranscriptionError.notEnoughMemory }
            throw TranscriptionError.auth
        }
    }

    public func write(_ transcript: TranscriptionResult, context: DictationContext) async throws -> TranscriptionResult {
        try await cloud.write(transcript, context: context)
    }
}

public enum DictationRoute {
    /// Something can transcribe a dictation: an AssemblyAI key, or the on-device
    /// model the settings pick, downloaded. Fully offline dictation needs no key.
    @MainActor public static var isAvailable: Bool {
        let settings = SettingsStore()
        return KeychainStore.hasModelKey
            || (settings.localTranscriptionEnabled && LocalModelStore.store(for: settings.localSpeechModel).state == .ready)
    }
}
