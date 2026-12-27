import Foundation
import VoiceIQSpeech

public enum LocalSpeechInference {
    /// Runs in this process. The Mac app goes through its helper instead.
    public static let identifySpeakers: LocalMeetingRunner = { request in
        try await LocalMeetingJob.run(request)
    }
}
