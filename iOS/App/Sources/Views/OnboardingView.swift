import SwiftUI
import VoiceIQCore

/// Four pages, each one benefit and what it needs: the microphone (with
/// VoiceiQ's keyboard dictating), the free on-device speech model, the
/// keyboard in Settings, and switching to it. No API key: dictation runs on
/// the device without one, and a key goes in Settings (or arrives from the
/// Mac through iCloud Keychain; once this device has agreed to it, it ticks
/// the model page by itself).
/// Each page watches `SetupMonitor`: when what it asks for is done, it shows
/// the check and moves on by itself; the last page stays, with its field to
/// dictate into. The page is saved as the user
/// moves, because iOS may end the app while they are in Settings.
struct OnboardingView: View {
    let onFinished: () -> Void
    @EnvironmentObject private var setup: SetupMonitor
    @State private var step = Step(rawValue: MobileSettings.onboardingPage) ?? .microphone
    @State private var forward = true
    /// Set when Back lands on a page that is already done, so it stays put
    /// instead of moving on again. Cleared by any forward move.
    @State private var stayPut = false
    /// Set by an automatic advance: the footer ignores taps for a moment, so a
    /// tap meant for the last page's button can't press the new page's.
    @State private var footerLocked = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// Bumped each time a page's setup completes, for the success haptic.
    @State private var completions = 0
    /// The CTAs hide while typing: with the keyboard's Done bar above them they
    /// covered the field the scroll view had just brought into view. The last
    /// page keeps them, since its keyboard opens by itself.
    @State private var keyboardShown = false
    @ObservedObject private var speechModel = LocalModelStore.store(for: SettingsStore().localSpeechModel)

    enum Step: Int, CaseIterable {
        case microphone, speech, addKeyboard, switchKeyboard

        /// Whether what this page asks for is done. Pages the user finishes by
        /// tapping Continue are never done on their own.
        func isDone(_ status: SetupStatus) -> Bool {
            switch self {
            // The Live Activities card shares the page; while it shows, the
            // page waits for Continue so the card can be read.
            case .microphone: return status.micGranted && status.liveActivitiesEnabled
            // Something can transcribe: the on-device model downloaded, or a
            // key this device has agreed to use (a synced key counts only then).
            case .speech: return status.hasKey || !LocalModelSupport.isAvailable
            case .addKeyboard: return status.keyboardAdded
            // The keyboard reports in only once it has run with Full Access,
            // so one signal proves both.
            case .switchKeyboard: return status.fullAccess
            }
        }

        /// The last page doesn't move on: its field is there to try the keyboard.
        var isLast: Bool { self == Step.allCases.last }
    }

    var body: some View {
        setupPages
        .background(Theme.Colors.canvas.ignoresSafeArea())
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            keyboardShown = true
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            keyboardShown = false
        }
        .onAppear { setup.refresh() }
        // A finished download makes dictation available; SetupStatus reads it.
        .onChange(of: speechModel.state == .ready) { _, _ in setup.refresh() }
        // A page whose setup is done when the user moves forward onto it, or
        // that gets done while it shows, checks off and moves on. Back onto a
        // done page stays put, so Back is never undone. With VoiceOver the
        // page announces the check and waits for Continue instead.
        .task(id: AutoAdvance(step: step, done: step.isDone(setup.status), stayPut: stayPut, voiceOver: voiceOver)) {
            let started = step
            guard started.isDone(setup.status), !stayPut else { return }
            if !voiceOver { completions += 1 }
            if voiceOver {
                // After VoiceOver has read the alert closing or the new page.
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled else { return }
                UIAccessibility.post(notification: .announcement,
                                     argument: started.isLast ? "VoiceiQ keyboard is on." : "Done. Continue when you’re ready.")
                return
            }
            guard !started.isLast else { return }
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled, step == started else { return }
            advance()
            footerLocked = true
        }
        // Its own task: the advance above changes the step, which cancels the
        // task that set the lock.
        .task(id: footerLocked) {
            guard footerLocked else { return }
            try? await Task.sleep(for: .seconds(0.6))
            footerLocked = false
        }
        .sensoryFeedback(.success, trigger: completions)
        .animation(.easeInOut(duration: 0.25), value: step)
    }

    private struct AutoAdvance: Equatable {
        let step: Step
        let done: Bool
        let stayPut: Bool
        let voiceOver: Bool
    }

    /// Whether the page will move on by itself, so it offers no Continue.
    private var autoAdvancing: Bool {
        step.isDone(setup.status) && !stayPut && !voiceOver
    }

    /// Continue for a done page. While the page is about to move on by itself
    /// it keeps its place in the layout but can't be seen or pressed.
    private var continueButton: some View {
        Button("Continue", action: advance)
            .buttonStyle(.primaryPill)
            .opacity(autoAdvancing ? 0 : 1)
            .disabled(autoAdvancing)
            .accessibilityHidden(autoAdvancing)
    }

    /// Back, except on the first page, which has nowhere to go back to.
    private var backAction: (() -> Void)? {
        step == .microphone ? nil : { back() }
    }

    private var setupPages: some View {
        VStack(spacing: 0) {
            OnboardingHeader(step: step.rawValue + 1, total: Step.allCases.count, back: backAction)
                .padding(.horizontal, Theme.Spacing.page)
                .padding(.top, Theme.Spacing.s)
                .readableWidth(560)
            ScrollView {
                page
                    .padding(.horizontal, Theme.Spacing.page)
                    .padding(.top, Theme.Spacing.xl)
                    .padding(.bottom, Theme.Spacing.xl)
                    .readableWidth(560)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            // Done above the keyboard, except on the last page: its own
            // footer is there, and the bubble covered Skip for now.
            .toolbar {
                if !step.isLast {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { UIApplication.shared.endEditing() }
                            .font(Theme.Fonts.label())
                    }
                }
            }
            if !keyboardShown || step.isLast {
                footer
                    .allowsHitTesting(!footerLocked)
                    .padding(.horizontal, Theme.Spacing.page)
                    .padding(.top, Theme.Spacing.m)
                    .padding(.bottom, Theme.Spacing.s)
                    .readableWidth(560)
            }
        }
        .onTapGesture { UIApplication.shared.endEditing() }
    }

    @ViewBuilder private var page: some View {
        Group {
            switch step {
            case .microphone: MicrophonePage()
            case .speech: SpeechPage()
            case .addKeyboard: AddKeyboardPage()
            case .switchKeyboard: SwitchKeyboardPage()
            }
        }
        .id(step)
        .transition(.asymmetric(
            insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
            removal: .opacity
        ))
    }

    @ViewBuilder private var footer: some View {
        let status = setup.status
        VStack(spacing: Theme.Spacing.s) {
            switch step {
            case .microphone:
                if status.micGranted {
                    continueButton
                } else if status.micDenied {
                    Button("Open Settings", action: openAppSettings).buttonStyle(.primaryPill)
                    Button("Set up later", action: advance).buttonStyle(.secondaryPill)
                } else {
                    // Continue, not Allow, and no way past without the system
                    // prompt (App Review 5.1.1(iv)); the prompt itself offers
                    // Don't Allow, and a denial gets Open Settings / Set up later.
                    Button("Continue", action: setup.requestMicrophone).buttonStyle(.primaryPill)
                }
            case .speech:
                if status.hasKey {
                    continueButton
                } else if case .downloading = speechModel.state {
                    // The download carries on in the background.
                    Button("Continue", action: advance).buttonStyle(.primaryPill)
                } else {
                    Button("Set up later", action: advance).buttonStyle(.secondaryPill)
                }
            case .addKeyboard:
                if status.keyboardAdded {
                    continueButton
                } else {
                    Button("Open VoiceiQ Settings", action: openAppSettings).buttonStyle(.primaryPill)
                    // Without the keyboard the last page has nothing to show;
                    // Home's Finish setup card picks it up later.
                    Button("Finish later", action: finish).buttonStyle(.secondaryPill)
                }
            case .switchKeyboard:
                if status.fullAccess {
                    Button("Start using VoiceiQ", action: finish).buttonStyle(.primaryPill)
                } else {
                    Button("Skip for now", action: finish).buttonStyle(.secondaryPill)
                }
            }
        }
    }

    private func advance() {
        UIApplication.shared.endEditing()
        guard let next = Step(rawValue: step.rawValue + 1) else { return }
        forward = true
        stayPut = false
        step = next
        MobileSettings.onboardingPage = next.rawValue
    }

    private func back() {
        UIApplication.shared.endEditing()
        guard let previous = Step(rawValue: step.rawValue - 1) else { return }
        forward = false
        stayPut = previous.isDone(setup.status)
        step = previous
        MobileSettings.onboardingPage = previous.rawValue
    }

    private func finish() {
        MobileSettings.onboardingPage = 0
        onFinished()
    }
}

/// VoiceiQ's page in the Settings app, where its Keyboards and permission
/// switches are. In the iOS 27 Simulator it opens Settings' home page, with
/// or without the empty `Settings.bundle` added as an attempt to fix that; a
/// real iPhone is unchecked. Settings' private `settings-navigation://`
/// address fails for third-party apps, and `app-prefs:<bundle ID>` also shows
/// the home page, so page 3 names the path: Apps › VoiceiQ › Keyboards.
@MainActor func openAppSettings() {
    UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!)
}

/// A round back button and a thin bar filled to the current page. The first
/// page has nowhere to go back to, so its button keeps its place unseen.
private struct OnboardingHeader: View {
    let step: Int
    let total: Int
    let back: (() -> Void)?

    var body: some View {
        HStack(spacing: Theme.Spacing.l) {
            Button { back?() } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Theme.Colors.ink)
                    .frame(width: 38, height: 38)
                    .overlay(Circle().strokeBorder(Theme.Colors.hairline, lineWidth: 1))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back")
            .opacity(back == nil ? 0 : 1)
            .disabled(back == nil)
            .accessibilityHidden(back == nil)
            Capsule()
                .fill(Theme.Colors.porcelain)
                .frame(height: 4)
                .overlay(alignment: .leading) {
                    GeometryReader { proxy in
                        Capsule()
                            .fill(Theme.Colors.ink)
                            .frame(width: proxy.size.width * CGFloat(step) / CGFloat(total))
                    }
                }
                .animation(.easeInOut(duration: 0.35), value: step)
                .accessibilityElement()
                .accessibilityLabel("Step \(step) of \(total)")
            Color.clear.frame(width: 44, height: 44)
        }
    }
}

/// A page's title in the display face, on one line, with one muted line under
/// it. The title shrinks to stay on its line, except at the accessibility
/// sizes, where it wraps rather than shrink past reading.
private struct StepTitle: View {
    let title: Text
    var detail: Text?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.s) {
            title
                .font(Theme.Fonts.display())
                .foregroundStyle(Theme.Colors.ink)
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(0.6)
            if let detail {
                detail
                    .font(Theme.Fonts.callout())
                    .foregroundStyle(Theme.Colors.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Pages

private struct MicrophonePage: View {
    @EnvironmentObject private var setup: SetupMonitor

    var body: some View {
        let status = setup.status
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            StepTitle(title: Text("Talk. VoiceiQ types."),
                      detail: Text("Dictate in any app and take meeting notes. VoiceiQ listens only while you ask."))
            DictationScene()
            Card {
                SetupCheckRow(symbol: "mic",
                              title: "Dictate with your voice",
                              detail: status.micDenied
                                  ? "The microphone is off. VoiceiQ can’t dictate or record without it."
                                  : "Used only while you dictate or record a meeting.",
                              state: status.micGranted ? .done("Allowed") : .todo)
            }
            LiveActivitiesOffCard()
        }
    }
}

/// The free on-device model, so dictation works with no account.
private struct SpeechPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            StepTitle(title: Text("Dictate for free"),
                      detail: Text("One download and VoiceiQ works on this \(UIDevice.current.localizedModel), with no account."))
            OnDeviceCard()
        }
        .cellularDownloadAlert()
    }
}

private struct AddKeyboardPage: View {
    @EnvironmentObject private var setup: SetupMonitor

    var body: some View {
        let status = setup.status
        VStack(alignment: .leading, spacing: Theme.Spacing.xl) {
            StepTitle(title: Text("Add the keyboard"),
                      detail: Text("Two switches in Settings. Come back and this page checks itself."))
            KeyboardSettingsWalkthrough()
            Card {
                SetupCheckRow(symbol: "keyboard",
                              title: "VoiceiQ in every app",
                              detail: "The VoiceiQ keyboard, added in Settings.",
                              state: status.keyboardAdded ? .done("Added") : .todo)
                Divider()
                SetupCheckRow(symbol: "lock.open",
                              title: "Dictation from the keyboard",
                              detail: "Allow Full Access. iOS shows it to VoiceiQ when the keyboard first opens, on the next page.",
                              state: status.fullAccess ? .done("Allowed") : status.keyboardAdded ? .waiting : .todo)
            }
            FullAccessPrivacyNote()
        }
    }
}

/// The field takes focus as the page opens, so the keyboard is up with its
/// globe key in view; above the field, the VoiceiQ keyboard's row to look for.
private struct SwitchKeyboardPage: View {
    @EnvironmentObject private var setup: SetupMonitor
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let status = setup.status
        // Everything has to fit above the keyboard, an iPhone SE's too: so
        // only the VoiceiQ keyboard's top row, the part that tells it apart,
        // and tighter spacing than the other pages.
        VStack(alignment: .leading, spacing: Theme.Spacing.m) {
            StepTitle(title: Text("Hold \(Image(systemName: "globe")) to switch"),
                      detail: Text("Then pick VoiceiQ, the keyboard with this row."))
            VoiceIQKeyboardDrawing(state: .idle, showsKeys: false)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("VoiceiQ’s top row: cursor control, paste, suggestions and a blue Dictate button.")
            TextField("Dictate here with VoiceiQ", text: $text, axis: .vertical)
                .font(Theme.Fonts.body())
                .lineLimit(1...3)
                .focused($focused)
                .padding(Theme.Spacing.m)
                .background(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous).fill(Theme.Colors.surface))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.field, style: .continuous)
                    .strokeBorder(focused ? Theme.Colors.accent : Theme.Colors.hairline, lineWidth: focused ? 1.5 : 1))
            // The keyboard reports in only once it runs with Full Access, so
            // one line covers both.
            SetupCheckRow(symbol: "character.cursor.ibeam",
                          title: status.fullAccess ? "VoiceiQ keyboard is on" : "Waiting for VoiceiQ",
                          detail: status.fullAccess ? "Tap Dictate and say something." : "Nothing ticks? Allow Full Access.",
                          state: status.fullAccess ? .done("Ready") : .todo) {
                Button("Settings", action: openAppSettings).buttonStyle(.compactSecondary)
            }
            if UIDevice.isPad {
                VStack(alignment: .leading, spacing: Theme.Spacing.m) {
                    GroupLabel(text: "Hardware keyboard")
                    Card { HardwareKeyboardSteps() }
                }
            }
        }
        // After the page has slid in: focus during the move drops the keyboard.
        // With VoiceOver, after the title has been read.
        .task {
            try? await Task.sleep(for: .seconds(voiceOver ? 2.5 : 0.45))
            guard !Task.isCancelled else { return }
            focused = true
        }
    }
}
