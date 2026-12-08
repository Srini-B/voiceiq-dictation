import Foundation
import os
import VoiceIQSpeech

enum Log {
    static let transcription = Logger(subsystem: "io.blue.voiceiq", category: "transcription")
}

public enum LocalSpeechInference {
    public static let makeSession: LocalSpeechSessionFactory = { model, audioURL, options in
        #if os(macOS)
        TranscribeSession(model: model, audioURL: audioURL, options: options)
        #else
        CohereSession(model: model, audioURL: audioURL, options: options)
        #endif
    }

    /// Runs in this process. The Mac app goes through its helper instead.
    public static let transcribeMeeting: LocalMeetingRunner = { request in
        try await LocalMeetingJob.run(request)
    }
}
