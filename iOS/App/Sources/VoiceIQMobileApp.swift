import AppIntents
import SwiftUI
import UIKit
import VoiceIQBridge
import VoiceIQCore

@MainActor
final class AppDelegate: NSObject, UIApplicationDelegate {
    /// Consent for a key this device saved itself is settled before anything
    /// reads the key.
    let model: AppModel = {
        KeychainStore.keepConsentForDeviceOnlyKey()
        #if DEBUG && targetEnvironment(simulator)
        // Simulator checks: a key no one agreed to here, as one synced from
        // another device arrives. Simulator only: on a device signed into
        // iCloud the key would sync to the owner's other devices.
        if ProcessInfo.processInfo.arguments.contains("-seedUnconsentedAssemblyAIKey"), KeychainStore.storedAPIKey(for: .assemblyAI) == nil {
            KeychainStore.saveAPIKey("debug-unconsented-key", for: .assemblyAI)
        }
        #endif
        // Settings shared with the Mac through iCloud, before onboarding or
        // anything else reads them; always on.
        SettingsSync.shared.start()
        return AppModel()
    }()

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        ModelWarmer.register()
        ModelWarmer.schedule()
        return true
    }

    func applicationWillTerminate(_ application: UIApplication) {
        // The recording is finalized to disk; the next launch transcribes it.
        model.prepareForTermination()
    }
}

@main
struct VoiceIQMobileApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        Theme.applyAppearance()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(delegate.model)
                .environmentObject(delegate.model.session)
                .environmentObject(delegate.model.setup)
                .tint(Theme.Colors.accent)
                .onOpenURL { delegate.model.open($0) }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                delegate.model.appBecameActive()
                TypingModelDownload.shared.startAutomaticallyIfNeeded()
            case .background: delegate.model.appEnteredBackground()
            default: break
            }
        }
    }
}

/// "Dictate with VoiceiQ" in Spotlight, Siri and the Shortcuts app with no
/// setup. With an iPad keyboard case attached no on-screen keyboard shows, so
/// this (or the Control Center control) is how a dictation starts: ⌘Space,
/// or a Full Keyboard Access command the user binds to it.
@available(iOS 18.0, *)
struct VoiceIQShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: ToggleDictationIntent(),
            phrases: [
                "Dictate with \(.applicationName)",
                "Start \(.applicationName) dictation",
            ],
            shortTitle: "Dictate",
            systemImageName: "mic.fill"
        )
    }
}
