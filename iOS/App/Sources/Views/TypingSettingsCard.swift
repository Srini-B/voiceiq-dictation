import SwiftUI
import VoiceIQBridge

/// The keyboard's typing switches, in Keyboard & Permissions. The keyboard (Hex's,
/// `iOS/Keyboard/Hex/FullKeyboard/FullKeyboardSettings.swift`) reads them from the App
/// Group each time it appears, so the keys here are Hex's own.
struct TypingSettingsCard: View {
    private static let defaults = UserDefaults(suiteName: SharedStore.appGroupID)

    @AppStorage("settings.keyboardAutocorrect", store: defaults) private var autocorrect = true
    @AppStorage("settings.keyboardAutoCapitalization", store: defaults) private var autoCapitalization = true
    @AppStorage("experiments.swipeTyping", store: defaults) private var slideToType = true
    @AppStorage("settings.keyboardHaptics", store: defaults) private var haptics = true
    @AppStorage("settings.keyboardNumberRow", store: defaults) private var numberRow = false
    @State private var confirmErase = false
    @State private var confirmCellular = false
    @State private var erased = false

    var body: some View {
        Card {
            Toggle("Auto-correction", isOn: $autocorrect)
            Toggle("Auto-capitalization", isOn: $autoCapitalization)
            Toggle("Slide to type", isOn: $slideToType)
            Toggle("Key haptics", isOn: $haptics)
            Toggle("Number row", isOn: $numberRow)
            Divider().overlay(Theme.Colors.hairline)
            SmartContextRow(download: .shared, confirmCellular: $confirmCellular)
            Divider().overlay(Theme.Colors.hairline)
            Text("Learning")
            Text("The keyboard learns where your thumbs land on each key, the words you keep, words of your own you type on three separate occasions, and the fixes you undo, so it corrects you less. It never learns in password fields. What it learns stays on this \(UIDevice.current.localizedModel) and is never sent anywhere.")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
            Button(erased ? "Erased" : "Erase what it learned", role: .destructive) { confirmErase = true }
                .buttonStyle(.compactSecondary)
                .disabled(erased)
        }
        .font(Theme.Fonts.body())
        .tint(Theme.Colors.accent)
        .confirmationDialog("Download 70 MB over cellular data?", isPresented: $confirmCellular, titleVisibility: .visible) {
            Button("Download") { TypingModelDownload.shared.start(overCellular: true) }
        }
        .confirmationDialog("Erase what the keyboard learned?", isPresented: $confirmErase, titleVisibility: .visible) {
            Button("Erase", role: .destructive) {
                Self.eraseLearning()
                erased = true
            }
        }
    }

    /// What Hex's `TypingJournal.delete` erases: the journal file, its switched-off
    /// fixes and the learned words, plus Adaptive touch's tap averages. `typingJournal.erasedAt` tells a keyboard that is
    /// still running to drop what it holds in memory.
    private static func eraseLearning() {
        guard let defaults else { return }
        // As `TypingJournal.delete` sets it (the app doesn't compile Hex's code): always later
        // than the last erase and than now, so a keyboard that loaded this second still drops
        // what it holds.
        let now = Date().timeIntervalSince1970
        defaults.set(max(now.nextUp, defaults.double(forKey: "typingJournal.erasedAt").nextUp), forKey: "typingJournal.erasedAt")
        defaults.removeObject(forKey: "typingJournal.disabledDictationFixes")
        for key in defaults.dictionaryRepresentation().keys
        where key == "keyboard.learnedWords" || key.hasPrefix("keyboard.learnedWords.") {
            defaults.removeObject(forKey: key)
        }
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID) {
            try? FileManager.default.removeItem(at: group.appendingPathComponent("typing-journal.json"))
        }
        resetTouchLearning()
    }

    /// What Hex's `AdaptiveTouchSettings.requestReset` writes: every keyboard holding
    /// older tap averages, in memory or on disk, drops them the next time it reads them.
    private static func resetTouchLearning() {
        guard let defaults else { return }
        let now = Date().timeIntervalSince1970
        defaults.set(max(now, defaults.double(forKey: "adaptiveTouch.resetAt") + 0.001), forKey: "adaptiveTouch.resetAt")
        defaults.removeObject(forKey: "adaptiveTouch.summary.taps")
        defaults.removeObject(forKey: "adaptiveTouch.summary.active")
        // Since Hex `e1f334b4` the keyboard keeps them in the App Group, where the app can remove them.
        if let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: SharedStore.appGroupID) {
            try? FileManager.default.removeItem(at: group.appendingPathComponent("adaptive-touch-v2.bin"))
        }
    }
}

/// Smart context autocorrect: Hex's on-device typing model, which reads the sentence so far to
/// catch typos that are real words and can fix the word before the one being typed. Where its
/// download stands, and the one thing to do about it.
private struct SmartContextRow: View {
    let download: TypingModelDownload
    @Binding var confirmCellular: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            Text("Smart context autocorrect")
            Text("Reads the whole sentence to catch typos that are real words, such as \u{201C}how can we fix thus?\u{201D}, and can fix the word behind the one you\u{2019}re typing. To undo a fix, press Delete, then tap what you typed in the suggestion strip. A fix to the word behind needs only one of the two. It runs only on this \(UIDevice.current.localizedModel).")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
            Text(status)
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
                .accessibilityIdentifier("smart-context-status")
            if case .downloading(let share) = download.state {
                ProgressView(value: share)
            }
            if download.isEligible, let action {
                Button(action.title, role: action.role, action: action.run)
                    .buttonStyle(.compactSecondary)
                    .accessibilityIdentifier("smart-context-action")
            }
        }
    }

    private var status: String {
        guard download.isEligible else { return "Needs an \(UIDevice.current.localizedModel) with 6 GB of memory." }
        switch download.state {
        case .downloading: return "Downloading the model\u{2026}"
        case .preparing: return "Preparing the model\u{2026}"
        case .failed: return "The model didn\u{2019}t download. Check your connection and free space, then try again."
        case .idle:
            if download.isInstalled { return "Ready. The model is on this \(UIDevice.current.localizedModel)." }
            return "The model (70 MB) downloads from GitHub on Wi-Fi."
        }
    }

    private struct Action {
        let title: String
        var role: ButtonRole?
        let run: () -> Void
    }

    private var action: Action? {
        switch download.state {
        case .downloading: return Action(title: "Cancel", run: download.cancel)
        case .preparing: return nil
        case .failed, .idle:
            if download.isInstalled {
                let size = ByteCountFormatter.string(fromByteCount: download.installedBytes, countStyle: .file)
                return Action(title: "Remove (\(size))", role: .destructive, run: download.remove)
            }
            let title = download.state == .failed ? "Try again" : "Download"
            return Action(title: title) {
                // Wi-Fi starts a Wi-Fi-only request; offline shows the connection message;
                // cellular (or not known yet) asks first.
                if download.network == .wifi || download.network == .offline { download.start() } else { confirmCellular = true }
            }
        }
    }
}
