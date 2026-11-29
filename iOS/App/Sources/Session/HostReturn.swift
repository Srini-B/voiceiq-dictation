import UIKit
import VoiceIQBridge
import VoiceIQCore

/// Sends the user back to the app they were typing in after the one-time
/// bounce. It needs no setup: any app is brought back by bundle ID, then by its
/// return link, else the user swipes back.
@MainActor
final class HostReturn {
    /// How long to wait for the recording to start before leaving the app.
    /// Leaving earlier than the engine start risks iOS refusing the mic.
    static let recordingWaitCeiling: TimeInterval = 0.6

    static let ownBundleID = Bundle.main.bundleIdentifier ?? "io.blue.voiceiq.ios"

    init() {
        // Left by the former Settings › Return to Apps page: the apps the
        // keyboard was used in, and return links that page let users save.
        // With no page to see or clear them, a wrong saved link would win
        // over the built-in table for good.
        UserDefaults.standard.removeObject(forKey: "hostReturn.records")
        UserDefaults.standard.removeObject(forKey: "hostReturn.overrides")
    }

    private func returnURL(for host: String) -> URL? {
        KnownAppSchemes.returnURL(forHostId: host)
    }

    /// Hosts that are not apps the user can be sent back to: system UI and
    /// extensions. They keep the swipe-back screen.
    static let notLaunchable: Set<String> = [
        ownBundleID,
        "com.apple.springboard",
        "com.apple.Spotlight",
        "com.apple.SafariViewService",
        "com.apple.ShortcutsUI",
        "com.apple.mobilesms.compose",
        "com.apple.AppleMediaServicesUI.ComposeReviewExtension",
    ]
    /// How long to wait for iOS to switch apps after a launch before
    /// treating it as failed and trying the URL.
    static let launchCheckDelay: TimeInterval = 1.0

    /// Sends the user back to `host` once `isRecording` says the mic is live
    /// (or the ceiling passes). Tries, in order: bringing the app to the front
    /// by bundle ID (resumes it where it was, works for any app), then its
    /// return URL. Calls `completion(false)` when the user has to swipe back.
    func returnToHost(_ host: String?, isRecording: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        guard let host, host != Self.ownBundleID else {
            completion(host == Self.ownBundleID)
            return
        }
        AppNames.lookUpIfNeeded(host)
        let url = returnURL(for: host)
        let launchable = !Self.notLaunchable.contains(host)
        guard launchable || url != nil else {
            SessionDiagnostics.note("return to \(host): no return link")
            completion(false)
            return
        }
        let deadline = Date().addingTimeInterval(Self.recordingWaitCeiling)
        func attempt() {
            guard isRecording() || Date() >= deadline else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { attempt() }
                return
            }
            guard launchable else {
                openURL(url, host: host, completion: completion)
                return
            }
            launch(host) { [weak self] launched in
                if launched {
                    completion(true)
                } else {
                    self?.openURL(url, host: host, completion: completion)
                }
            }
        }
        attempt()
    }

    /// Brings the host to the front and confirms that VoiceiQ actually left
    /// the foreground; the private call can report success and do nothing.
    private func launch(_ host: String, completion: @escaping (Bool) -> Void) {
        guard AppLauncher.open(bundleID: host) else {
            SessionDiagnostics.note("return to \(host): launch refused")
            completion(false)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.launchCheckDelay) {
            let left = UIApplication.shared.applicationState != .active
            SessionDiagnostics.note("return to \(host): \(left ? "launched" : "launch did not leave the app")")
            completion(left)
        }
    }

    private func openURL(_ url: URL?, host: String, completion: @escaping (Bool) -> Void) {
        guard let url else {
            SessionDiagnostics.note("return to \(host): no return link")
            completion(false)
            return
        }
        // A universal link must open the app or fail: in Safari it would
        // count as a return while leaving the user's draft behind.
        let web = url.scheme == "https" || url.scheme == "http"
        UIApplication.shared.open(url, options: web ? [.universalLinksOnly: true] : [:]) { opened in
            SessionDiagnostics.note("return to \(host): url \(opened ? "opened" : "failed")")
            completion(opened)
        }
    }
}
