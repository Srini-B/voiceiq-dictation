import SwiftUI
import VoiceIQCore

/// Settings › Speech model.
struct KeysView: View {
    var body: some View {
        ScrollView {
            ModelKeysForm()
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.vertical, Theme.Spacing.l)
                .readableWidth()
        }
        .keyboardDismissable()
        .groupedBackground()
        .navigationTitle("Speech model")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// What dictation runs on. Without an AssemblyAI key that is the free
/// on-device model, so its card comes first; the AssemblyAI account is
/// optional. With a key stored, only the key's card shows, as before.
struct ModelKeysForm: View {
    @State private var hasKey = KeychainStore.hasModelKey

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            if !hasKey, LocalModelSupport.isAvailable {
                OnDeviceCard()
            }
            KeyCard()
        }
        .cellularDownloadAlert()
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            if note.object as? String == KeychainStore.Secret.assemblyAI.settingKey { hasKey = KeychainStore.hasModelKey }
        }
    }
}

/// The on-device model the settings pick: download it, follow its progress,
/// or see that it is ready. Onboarding shows it too.
struct OnDeviceCard: View {
    private let settings = SettingsStore()
    @ObservedObject private var store = LocalModelStore.store(for: SettingsStore().localSpeechModel)
    @State private var onDevice = SettingsStore().localTranscriptionEnabled

    var body: some View {
        Card {
            HStack(spacing: Theme.Spacing.m) {
                BrandTile(systemImage: UIDevice.isPad ? "ipad" : "iphone", size: 32)
                Text("On this \(UIDevice.current.localizedModel)").font(Theme.Fonts.headline()).foregroundStyle(Theme.Colors.ink)
                Spacer(minLength: 0)
                if store.state == .ready, onDevice {
                    StatusChip(text: "Ready", tone: .done)
                } else {
                    StatusChip(text: "Free", tone: .live)
                }
            }
            Text("\(store.displayName) turns your voice into text on this \(UIDevice.current.localizedModel), so it never leaves it. Free, with no account. A one-time download of \(size).")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
            action
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            if note.object as? String == "transcriptionSource" { onDevice = settings.localTranscriptionEnabled }
        }
    }

    @ViewBuilder private var action: some View {
        switch store.state {
        case .notDownloaded, .failed:
            if case .failed(let message) = store.state {
                Text(message).font(Theme.Fonts.footnote()).foregroundStyle(Theme.Colors.recording)
            }
            Button("Download (\(size))", action: use).buttonStyle(.primaryPill)
        case .downloading(let progress):
            HStack(spacing: Theme.Spacing.m) {
                ProgressView(value: progress).accessibilityLabel("Downloading \(store.displayName)")
                Text(progress.formatted(.percent.precision(.fractionLength(0))))
                    .font(Theme.Fonts.footnote())
                    .foregroundStyle(Theme.Colors.muted)
                    .monospacedDigit()
                Button("Cancel") { store.cancelDownload() }.buttonStyle(.compactSecondary)
            }
        case .ready:
            if !onDevice { Button("Use on this \(UIDevice.current.localizedModel)", action: use).buttonStyle(.primaryPill) }
        case .deleting, .unsupported:
            EmptyView()
        }
    }

    /// Picks on-device dictation over an earlier AssemblyAI choice, and
    /// fetches the model if it is missing.
    private func use() {
        // Only over an AssemblyAI choice: left unchosen, the source goes back
        // to AssemblyAI when a key is added later.
        if !settings.localTranscriptionEnabled { settings.setDictationSource(.onDevice) }
        onDevice = true
        if store.state != .ready { store.download() }
    }

    private var size: String { ByteCountFormatter.string(fromByteCount: store.downloadBytes, countStyle: .file) }
}

/// The saved-or-not AssemblyAI key, with its purpose, a field and its actions.
/// VoiceiQ uses a key only once the user has agreed on this device to what
/// AssemblyAI receives (`KeychainStore.hasAssemblyAIConsent`): before saving
/// one here, or, for a key that arrived from another device, from this card.
private struct KeyCard: View {
    @State private var text = ""
    @State private var stored = false
    @State private var consented = KeychainStore.hasAssemblyAIConsent
    /// Agreeing to an already stored key, from the consent sheet.
    @State private var reviewingStored = false
    @State private var replacing = false
    @State private var checking = false
    @State private var message: String?
    /// A checked key waiting for the consent sheet's answer.
    @State private var awaitingConsent: String?
    /// AssemblyAI could not be reached to check the waiting key.
    @State private var unchecked = false
    @State private var confirmingRemove = false
    @FocusState private var focused: Bool

    var body: some View {
        Card {
            HStack(spacing: Theme.Spacing.m) {
                BrandTile(systemImage: "waveform", size: 32)
                Text("AssemblyAI").font(Theme.Fonts.headline()).foregroundStyle(Theme.Colors.ink)
                Spacer(minLength: 0)
                if stored && consented {
                    StatusChip(text: "Saved", tone: .done)
                } else if stored {
                    StatusChip(text: "Not in use", tone: .pending)
                } else {
                    StatusChip(text: "Optional", tone: .off)
                }
            }
            Text(stored && !consented
                 ? "A key from your other devices is in your iCloud Keychain. VoiceiQ doesn't use it on this \(UIDevice.current.localizedModel) until you agree to what it sends to AssemblyAI."
                 : stored
                 ? "Your own AssemblyAI account transcribes and writes your dictations and notes. Your key is stored in your Keychain and only ever sent to AssemblyAI. With iCloud Keychain on, it syncs to your Mac and other devices, and removing it here removes it there too."
                 : "Use your own AssemblyAI account (optional). With it, AssemblyAI transcribes in the cloud, applies your writing rules and transcribes Notes. VoiceiQ sells nothing: the account, and its terms, are between you and AssemblyAI. Your key stays in your Keychain, syncs to your Mac with iCloud Keychain, and is only ever sent to AssemblyAI.")
                .font(Theme.Fonts.footnote())
                .foregroundStyle(Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)

            if stored && !consented {
                HStack(spacing: Theme.Spacing.s) {
                    Button("Review and use") { reviewingStored = true }.buttonStyle(.compactPrimary)
                    Spacer(minLength: 0)
                    Button("Remove") { confirmingRemove = true }.buttonStyle(.compactDestructive)
                }
            } else if stored && !replacing {
                HStack(spacing: Theme.Spacing.s) {
                    Text("••••••••••••")
                        .font(Theme.Fonts.code)
                        .foregroundStyle(Theme.Colors.muted)
                    Spacer(minLength: 0)
                    Button("Replace") { replacing = true; focused = true }.buttonStyle(.compactSecondary)
                    Button("Remove") { confirmingRemove = true }.buttonStyle(.compactDestructive)
                }
                .padding(.leading, Theme.Spacing.m)
                .padding(.trailing, 6)
                .frame(minHeight: 48)
                .background(fieldBackground)
            } else {
                HStack(spacing: Theme.Spacing.s) {
                    SecureField("", text: $text, prompt: Text("Paste your AssemblyAI key").font(Theme.Fonts.callout()))
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(Theme.Fonts.code)
                        .focused($focused)
                        .submitLabel(.done)
                        .onSubmit { Task { await check() } }
                    if checking {
                        ProgressView().padding(.horizontal, Theme.Spacing.m)
                    } else {
                        Button("Save") { Task { await check() } }
                            .buttonStyle(.compactPrimary)
                            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
                .padding(.leading, Theme.Spacing.m)
                .padding(.trailing, 6)
                .frame(minHeight: 48)
                .background(fieldBackground)
                Link(destination: URL(string: "https://www.assemblyai.com/dashboard/api-keys")!) {
                    Label("Your keys in the AssemblyAI dashboard", systemImage: "arrow.up.right")
                        .labelStyle(TrailingIconLabelStyle())
                        .font(Theme.Fonts.label())
                        .foregroundStyle(Theme.Colors.accent)
                }
            }

            if let message {
                Text(message)
                    .font(Theme.Fonts.footnote())
                    .foregroundStyle(message.hasPrefix("Saved") ? Theme.Colors.muted : Theme.Colors.recording)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onAppear {
            refresh()
            #if DEBUG
            // Simulator checks: the consent sheet with no working key.
            if ProcessInfo.processInfo.arguments.contains("-previewAssemblyAIConsent") { reviewingStored = true }
            #endif
        }
        // A key added or removed on another device arrives through iCloud
        // Keychain. Never swap out a field the user is typing in…
        .onReceive(NotificationCenter.default.publisher(for: .gtSettingDidChange).receive(on: RunLoop.main)) { note in
            if note.object as? String == KeychainStore.Secret.assemblyAI.settingKey, text.isEmpty, !checking { refresh() }
        }
        // …and catch up on a change skipped while it held text.
        .onChange(of: text) { _, value in
            if value.isEmpty, !checking { refresh() }
        }
        .confirmationDialog("Remove your AssemblyAI key?", isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button("Remove Key", role: .destructive, action: remove)
        } message: {
            Text("With iCloud Keychain on, it's removed from your Mac and other devices too.")
        }
        .sheet(isPresented: Binding(get: { awaitingConsent != nil || reviewingStored },
                                    set: { if !$0 { awaitingConsent = nil; reviewingStored = false } })) {
            AssemblyAIConsentSheet(agree: {
                KeychainStore.recordAssemblyAIConsent()
                if let key = awaitingConsent { save(key) }
                awaitingConsent = nil
                reviewingStored = false
                refresh()
            }, decline: { awaitingConsent = nil; reviewingStored = false })
        }
    }

    private var fieldBackground: some View {
        RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
            .fill(Theme.Colors.surfaceNested)
            .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                .strokeBorder(focused ? Theme.Colors.accent : Theme.Colors.hairline, lineWidth: focused ? 1.5 : 0.5))
    }

    private func refresh() {
        stored = KeychainStore.storedAPIKey() != nil
        consented = KeychainStore.hasAssemblyAIConsent
    }

    private func remove() {
        _ = KeychainStore.deleteAPIKey(notify: true)
        refresh()
        replacing = false
        message = nil
    }

    /// Checks the key with AssemblyAI (only the key is sent), then asks for
    /// consent before saving it.
    private func check() async {
        let key = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty, !checking else { return }
        // The keyboard would hide the answer under the field.
        focused = false
        checking = true
        defer { checking = false }
        let check = await AssemblyAIClient(apiKey: { key }).validateKey()
        if case .rejected = check {
            message = "AssemblyAI didn't accept that key. Check it in your AssemblyAI dashboard."
            return
        }
        message = nil
        unchecked = check == .unreachable
        // Replacing a key this device already agreed to use asks nothing new.
        if consented { save(key) } else { awaitingConsent = key }
    }

    private func save(_ key: String) {
        guard KeychainStore.saveAPIKey(key) else {
            message = "Couldn't save to the Keychain. Try again."
            return
        }
        text = ""
        refresh()
        replacing = false
        message = unchecked ? "Saved. It will be checked on your first dictation." : nil
    }
}

/// Shown before an AssemblyAI key is saved: what VoiceiQ sends to
/// AssemblyAI once it has a key, and that it sends nothing without one.
struct AssemblyAIConsentSheet: View {
    let agree: () -> Void
    let decline: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.Spacing.l) {
                    Text("Send your audio to AssemblyAI?")
                        .font(Theme.Fonts.title2())
                        .foregroundStyle(Theme.Colors.ink)
                    Text("With your key, VoiceiQ sends this to AssemblyAI, Inc., a speech-to-text service in the United States, using your AssemblyAI account:")
                        .font(Theme.Fonts.body())
                        .foregroundStyle(Theme.Colors.ink)
                        .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                        CheckLine(title: "Your dictations' audio", detail: "To turn it into text. With dictation set to On device, the audio is sent only when the on-device model can't transcribe it.", done: true)
                        CheckLine(title: "Dictation text and its context", detail: "To write it by your writing rules: the text, your custom rules and Dictionary terms, the app's name and the text around the cursor.", done: true)
                        CheckLine(title: "Notes", detail: "A note's audio, your Dictionary terms and, with Calendar on, the event's title and invitees, for its transcript and summary; and the questions you ask about it.", done: true)
                    }
                    Text("AssemblyAI handles this data under its own terms and privacy policy. VoiceiQ has no server of its own and sees none of it. Remove the key in Settings › Speech model at any time to stop. Without a key, or until you agree here, nothing is sent to AssemblyAI.")
                        .font(Theme.Fonts.footnote())
                        .foregroundStyle(Theme.Colors.muted)
                        .fixedSize(horizontal: false, vertical: true)
                    Link("AssemblyAI's privacy policy", destination: URL(string: "https://www.assemblyai.com/legal/privacy-policy")!)
                        .font(Theme.Fonts.label())
                    VStack(spacing: Theme.Spacing.s) {
                        Button("Agree and use AssemblyAI", action: agree).buttonStyle(.primaryPill)
                        Button("Not now", action: decline).buttonStyle(.secondaryPill)
                    }
                    .padding(.top, Theme.Spacing.s)
                }
                .padding(Theme.Spacing.page)
                .readableWidth()
            }
            .groupedBackground()
        }
        .interactiveDismissDisabled()
        .presentationDetents([.large])
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.imageScale(.small)
        }
    }
}
