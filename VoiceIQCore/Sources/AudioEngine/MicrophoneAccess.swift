#if os(macOS)
import AVFoundation
import Foundation

/// What the Mac app does about the microphone grant when a dictation or a
/// meeting starts.
///
/// A denied or restricted microphone records only silence, so a press must
/// not start a dictation the user would talk through for nothing. Not yet
/// asked (`.notDetermined`) still starts: that first capture is what makes
/// macOS show its prompt. The behaviour follows Blurt, MIT licence,
/// Copyright (c) 2026 Alex Kroman (github.com/AssemblyAI/blurt `43f6b51`).
public enum MicrophoneAccess {
    /// What the pill says when the grant is off.
    public static let offNotice = "Microphone access is off — re-enable it in System Settings → Privacy & Security"

    /// The Privacy & Security › Microphone pane.
    public static let settingsURL = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!

    /// The notice that refuses a press, or nil when the dictation may start.
    public static func pressBlocker(micStatus: AVAuthorizationStatus) -> String? {
        switch micStatus {
        case .denied, .restricted: return offNotice
        case .authorized, .notDetermined: return nil
        @unknown default: return nil
        }
    }
}
#endif
