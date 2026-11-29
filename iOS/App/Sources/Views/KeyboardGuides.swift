import SwiftUI

// Drawings for setup: turning the keyboard on in Settings, switching to it
// with the globe key, and the VoiceiQ keyboard itself. They loop while on
// screen; with Reduce Motion each holds its most telling frame.

/// VoiceiQ's page in Settings, then Keyboards: the VoiceiQ switch, Allow Full
/// Access and its alert, with a caption for each step under the drawing.
struct KeyboardSettingsWalkthrough: View {
    @State private var phase = Phase.appPage
    /// With Reduce Motion the drawing holds its last frame, so every caption
    /// reads as current.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Phase: Int, CaseIterable, LoopPhase {
        case appPage, tapKeyboards, keyboardsPage, voiceIQOn, tapFullAccess, alert, tapAllow, done

        var hold: Double {
            switch self {
            case .appPage: return 1.2
            case .tapKeyboards, .tapFullAccess, .tapAllow: return 0.6
            case .keyboardsPage: return 0.8
            case .voiceIQOn: return 1.0
            case .alert: return 1.3
            case .done: return 2.2
            }
        }

        /// Which caption line this frame illustrates.
        var instruction: Int {
            switch self {
            case .appPage, .tapKeyboards: return 0
            case .keyboardsPage, .voiceIQOn: return 1
            case .tapFullAccess, .alert, .tapAllow, .done: return 2
            }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Spacing.l) {
            screen
                .frame(height: 176)
                .dynamicTypeSize(...DynamicTypeSize.xLarge)
                .clipShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Colors.hairline, lineWidth: 1))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Theme.Spacing.s) {
                GuideInstruction(number: 1, text: Text("Tap **Keyboards**"), current: reduceMotion || phase.instruction == 0)
                GuideInstruction(number: 2, text: Text("Turn on **VoiceiQ**"), current: reduceMotion || phase.instruction == 1)
                GuideInstruction(number: 3, text: Text("Turn on **Allow Full Access**, then tap **Allow**"), current: reduceMotion || phase.instruction == 2)
                // iOS sometimes opens Settings at its home page instead.
                Text("In Settings: Apps › VoiceiQ › Keyboards")
                    .font(Theme.Fonts.footnote())
                    .foregroundStyle(Theme.Colors.muted)
                    .padding(.top, Theme.Spacing.xs)
            }
        }
        .loopingPhases($phase, still: .done)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("In Settings, Apps, VoiceiQ: tap Keyboards, turn on VoiceiQ, then turn on Allow Full Access and tap Allow.")
    }

    private var screen: some View {
        ZStack {
            Theme.Colors.grouped
            if phase.rawValue < Phase.keyboardsPage.rawValue {
                appPage.transition(.move(edge: .leading))
            } else {
                keyboardsPage.transition(.move(edge: .trailing))
            }
            if phase == .alert || phase == .tapAllow {
                Color.black.opacity(0.2).transition(.opacity)
                FullAccessAlert(tapping: phase == .tapAllow)
                    .transition(.scale(scale: 1.1).combined(with: .opacity))
            }
        }
    }

    private var appPage: some View {
        VStack(spacing: 0) {
            MockNavigationBar(back: "Apps", title: "VoiceiQ")
            MockGroup {
                MockRow(title: "Microphone") { MockSwitch(on: true) }
                MockRow(title: "Keyboards", tapping: phase == .tapKeyboards) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Colors.faint)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var keyboardsPage: some View {
        VStack(spacing: 0) {
            MockNavigationBar(back: "VoiceiQ", title: "Keyboards")
            MockGroup {
                MockRow(title: "VoiceiQ", tapping: phase == .voiceIQOn) {
                    MockSwitch(on: phase.rawValue >= Phase.voiceIQOn.rawValue)
                }
                MockRow(title: "Allow Full Access", tapping: phase == .tapFullAccess) {
                    MockSwitch(on: phase == .done)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// Touch and hold the globe key, and pick VoiceiQ in the menu that opens.
struct GlobeSwitchDemo: View {
    @State private var phase = Phase.idle

    enum Phase: Int, CaseIterable, LoopPhase {
        case idle, holding, menu, pickVoiceIQ, switched

        var hold: Double {
            switch self {
            case .idle: return 1.0
            case .holding: return 0.8
            case .menu: return 0.8
            case .pickVoiceIQ: return 0.9
            case .switched: return 1.8
            }
        }
    }

    var body: some View {
        let pressed = phase == .holding || phase == .menu || phase == .pickVoiceIQ
        let menuShown = phase == .menu || phase == .pickVoiceIQ
        VStack(spacing: 6) {
            // Blank keys, so the menu opens over the keyboard as it does in iOS.
            ForEach([10, 9], id: \.self) { count in
                HStack(spacing: 5) {
                    ForEach(0..<count, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.Colors.surface).frame(height: 34)
                    }
                }
                .padding(.horizontal, count == 9 ? 16 : 0)
            }
            HStack(spacing: Theme.Spacing.s) {
                KeyCapShape(width: 56) {
                    Image(systemName: "globe").font(.system(size: 20, weight: .regular)).foregroundStyle(Theme.Colors.inkSecondary)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .trim(from: 0, to: pressed ? 1 : 0)
                        .stroke(Theme.Colors.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .animation(phase == .holding ? .linear(duration: 0.7) : .default, value: pressed)
                )
                .overlay(TouchDot(visible: pressed && !menuShown, size: 52))
                KeyCapShape(width: nil) {
                    Text(phase == .switched ? "VoiceiQ" : "space")
                        .font(Theme.Fonts.footnote())
                        .foregroundStyle(phase == .switched ? Theme.Colors.ink : Theme.Colors.faint)
                        .contentTransition(.opacity)
                }
                if phase == .switched {
                    TalkKeyGlyph(size: 44).transition(.scale.combined(with: .opacity))
                } else {
                    KeyCapShape(width: 44) {
                        Image(systemName: "return").font(.system(size: 15)).foregroundStyle(Theme.Colors.inkSecondary)
                    }
                }
            }
        }
        .padding(Theme.Spacing.s)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Colors.grouped))
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Colors.hairline, lineWidth: 1))
        .overlay(alignment: .bottomLeading) {
            KeyboardMenu(voiceIQSelected: phase == .pickVoiceIQ)
                .padding(.leading, Theme.Spacing.s)
                .padding(.bottom, 44 + Theme.Spacing.s + 6)
                .opacity(menuShown ? 1 : 0)
                .scaleEffect(menuShown ? 1 : 0.7, anchor: .bottomLeading)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .loopingPhases($phase, still: .pickVoiceIQ)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Touch and hold the globe key below the keyboard, then choose VoiceiQ.")
    }
}

/// A numbered line under a guide; the one the animation is showing is in ink,
/// the others recede.
struct GuideInstruction: View {
    let number: Int
    let text: Text
    var current = true

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Theme.Spacing.s) {
            Text("\(number)")
                .font(Theme.Fonts.caption())
                .foregroundStyle(current ? Theme.Colors.onAccent : Theme.Colors.muted)
                .frame(width: 22, height: 22)
                .background(Circle().fill(current ? Theme.Colors.accent : Theme.Colors.porcelain))
            text
                .font(Theme.Fonts.callout())
                .foregroundStyle(current ? Theme.Colors.ink : Theme.Colors.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .animation(.easeInOut(duration: 0.25), value: current)
    }
}

/// VoiceiQ's Talk key: a blue rounded square with the talk mark.
struct TalkKeyGlyph: View {
    var size: CGFloat = 44

    var body: some View {
        RoundedRectangle(cornerRadius: size / 3, style: .continuous)
            .fill(Theme.Colors.accent)
            .frame(width: size, height: size)
            .overlay { TalkMark(height: (size * 0.45).rounded()).foregroundStyle(Theme.Colors.onAccent) }
    }
}

/// A key on a drawn keyboard: a fill rectangle holding a label.
struct KeyCapShape<Label: View>: View {
    let width: CGFloat?
    var height: CGFloat = 44
    @ViewBuilder var label: Label

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Theme.Colors.surface)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.Colors.hairline, lineWidth: 1))
            .overlay(label)
            .frame(width: width, height: height)
            .frame(maxWidth: width == nil ? .infinity : nil)
    }
}

/// The menu iOS shows while the globe key is held.
private struct KeyboardMenu: View {
    let voiceIQSelected: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            item("English (US)", selected: !voiceIQSelected)
            item("VoiceiQ", selected: voiceIQSelected)
        }
        .padding(6)
        .frame(width: 184, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Colors.surface)
            .vqFloatingShadow())
        .overlay(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).strokeBorder(Theme.Colors.hairline, lineWidth: 1))
    }

    private func item(_ title: String, selected: Bool) -> some View {
        HStack {
            Text(title).font(Theme.Fonts.callout()).foregroundStyle(Theme.Colors.ink)
            Spacer()
            if selected {
                Image(systemName: "checkmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.Colors.accent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Capsule().fill(selected ? Theme.Colors.accentSoft : .clear))
        .overlay(alignment: .trailing) {
            TouchDot(visible: selected && title == "VoiceiQ", size: 36).padding(.trailing, 20)
        }
    }
}

// MARK: - Settings drawing

private struct MockNavigationBar: View {
    let back: String
    let title: String

    var body: some View {
        ZStack {
            Text(title).font(Theme.Fonts.headline()).foregroundStyle(Theme.Colors.ink)
            HStack(spacing: 2) {
                Image(systemName: "chevron.left").font(.system(size: 14, weight: .semibold))
                Text(back).font(Theme.Fonts.callout())
                Spacer()
            }
            .foregroundStyle(Theme.Colors.inkSecondary)
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 48)
    }
}

private struct MockGroup<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Colors.surface))
            .padding(.horizontal, Theme.Spacing.m)
            .padding(.top, Theme.Spacing.s)
    }
}

private struct MockRow<Accessory: View>: View {
    let title: String
    var tapping = false
    @ViewBuilder var accessory: Accessory

    var body: some View {
        HStack {
            Text(title).font(Theme.Fonts.callout()).foregroundStyle(Theme.Colors.ink)
            Spacer()
            accessory.overlay(TouchDot(visible: tapping, size: 40))
        }
        .padding(.horizontal, Theme.Spacing.m)
        .frame(height: 46)
    }
}

/// A drawn switch, green when on as in Settings.
private struct MockSwitch: View {
    let on: Bool

    var body: some View {
        Capsule()
            .fill(on ? Theme.Colors.success : Theme.Colors.faint.opacity(0.5))
            .frame(width: 44, height: 26)
            .overlay(alignment: on ? .trailing : .leading) {
                Circle().fill(.white).frame(width: 22, height: 22).padding(2)
                    .shadow(color: .black.opacity(0.15), radius: 1.5, y: 1)
            }
    }
}

private struct FullAccessAlert: View {
    let tapping: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("Allow Full Access for “VoiceiQ” Keyboards?")
                .font(Theme.Fonts.label())
                .foregroundStyle(Theme.Colors.ink)
                .multilineTextAlignment(.center)
                .padding(Theme.Spacing.l)
            Rectangle().fill(Theme.Colors.hairline).frame(height: 1)
            HStack(spacing: 0) {
                Text("Don’t Allow").frame(maxWidth: .infinity)
                Rectangle().fill(Theme.Colors.hairline).frame(width: 1)
                Text("Allow").fontWeight(.semibold).frame(maxWidth: .infinity)
                    .overlay(TouchDot(visible: tapping, size: 40))
            }
            .font(Theme.Fonts.callout())
            .foregroundStyle(Theme.Colors.accent)
            .frame(height: 42)
        }
        .frame(width: 236)
        .background(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous).fill(Theme.Colors.surface))
        .vqFloatingShadow()
    }
}

/// Where a finger is touching.
struct TouchDot: View {
    let visible: Bool
    var size: CGFloat = 40

    var body: some View {
        Circle()
            .fill(Theme.Colors.accent.opacity(0.18))
            .overlay(Circle().strokeBorder(Theme.Colors.accent.opacity(0.5), lineWidth: 2))
            .frame(width: size, height: size)
            .scaleEffect(visible ? 1 : 1.6)
            .opacity(visible ? 1 : 0)
            .allowsHitTesting(false)
    }
}

// MARK: - Looping

/// One frame of a looping animation and how long it stays on screen.
protocol LoopPhase: CaseIterable, Sendable {
    var hold: Double { get }
}

extension View {
    /// Steps `phase` through every case of its type, holding each for its
    /// `hold`, for as long as the view is on screen. With Reduce Motion it
    /// shows `still` and stays there.
    func loopingPhases<Phase: LoopPhase>(_ phase: Binding<Phase>, still: Phase) -> some View {
        modifier(LoopingPhases(phase: phase, still: still))
    }
}

private struct LoopingPhases<Phase: LoopPhase>: ViewModifier {
    @Binding var phase: Phase
    let still: Phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onAppear { if reduceMotion { phase = still } }
            .task(id: reduceMotion) {
                guard !reduceMotion else {
                    phase = still
                    return
                }
                while !Task.isCancelled {
                    for next in Phase.allCases {
                        withAnimation(.spring(response: 0.45, dampingFraction: 0.86)) { phase = next }
                        try? await Task.sleep(for: .seconds(next.hold))
                        if Task.isCancelled { return }
                    }
                }
            }
    }
}

// MARK: - VoiceiQ keyboard drawing

/// A reply written by voice on VoiceiQ's keyboard: the Dictate button
/// pressed, the recording row with its timer over the red glow, Writing…,
/// then the finished sentence in the field.
struct DictationScene: View {
    @State private var phase = Phase.idle

    enum Phase: Int, CaseIterable, LoopPhase {
        case idle, press, second1, second2, second3, writing, typed
        var hold: Double { [1.0, 0.35, 1.0, 1.0, 1.0, 0.9, 2.6][rawValue] }
    }

    private var keyboardState: VoiceIQKeyboardDrawing.Mode {
        switch phase {
        case .idle, .typed: return .idle
        case .press: return .pressing
        case .second1: return .recording(seconds: 1)
        case .second2: return .recording(seconds: 2)
        case .second3: return .recording(seconds: 3)
        case .writing: return .writing
        }
    }

    var body: some View {
        VStack(spacing: Theme.Spacing.s) {
            Text(phase == .typed ? "Running ten minutes late. Start without me, I’ll catch up!" : "Message")
                .font(Theme.Fonts.callout())
                .foregroundStyle(phase == .typed ? Theme.Colors.ink : Theme.Colors.faint)
                // Two lines kept for the sentence, so the keyboard below
                // doesn't jump when it arrives.
                .lineLimit(2, reservesSpace: true)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                // Only fade in: the outgoing text leaves at once, so two
                // never show on top of each other.
                .transition(.asymmetric(insertion: .opacity, removal: .identity))
                .id(phase == .typed)
                .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.Colors.surface))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.Colors.hairline, lineWidth: 1))
            VoiceIQKeyboardDrawing(state: keyboardState)
        }
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .loopingPhases($phase, still: .second2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("On the VoiceiQ keyboard, tap Dictate, talk, and VoiceiQ types what you said.")
    }
}

/// VoiceiQ's keyboard as it looks in use, drawn after its own colours and
/// proportions (`KeyboardView`, `FullKeyboardPalette`, `KeyboardMetrics`),
/// scaled to the page: the suggestion row with
/// cursor control, Paste last and the blue Dictate pill, the letter keys, and
/// while it records, Cancel, the timer and Stop in one capsule over the red
/// glow that rises with the voice.
struct VoiceIQKeyboardDrawing: View {
    enum Mode: Equatable {
        case idle, pressing, writing
        case recording(seconds: Int)
    }

    var state: Mode
    var keyHeight: CGFloat = 38
    /// The globe and mic iOS draws under a keyboard on Face ID iPhones.
    var showsGlobe = false

    private static let backdrop = Theme.Colors.dynamic(light: 0xDFE1E6, dark: 0x17181A)
    private static let key = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : .white })
    /// The keyboard's blue (`KeyboardPalette.accent`), a shade off the app's in dark.
    private static let accent = Theme.Colors.dynamic(light: 0x2252BC, dark: 0x5786F0)
    private static let label = Color(UIColor { $0.userInterfaceStyle == .dark ? .white : .black })
    private static let stripText = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.58) : UIColor(white: 0, alpha: 0.67) })
    /// The keyboard's recording red (`KeyboardPalette.recording`).
    private static let recordingRed = Color(red: 0.92, green: 0.26, blue: 0.21)

    private let rows: [[String]] = [
        ["Q", "W", "E", "R", "T", "Y", "U", "I", "O", "P"],
        ["A", "S", "D", "F", "G", "H", "J", "K", "L"],
        ["Z", "X", "C", "V", "B", "N", "M"],
    ]

    var body: some View {
        GeometryReader { proxy in
            let gap: CGFloat = 6
            let unit = (proxy.size.width - 2 * Self.side - 9 * gap) / 10
            VStack(spacing: 0) {
                suggestionRow.frame(height: 44)
                VStack(spacing: rowGap) {
                    letterRow(rows[0], unit: unit, gap: gap)
                    letterRow(rows[1], unit: unit, gap: gap)
                    HStack(spacing: gap) {
                        functionKey("shift.fill").frame(width: unit * 1.3)
                        Spacer(minLength: 0)
                        letterRow(rows[2], unit: unit, gap: gap)
                        Spacer(minLength: 0)
                        functionKey("delete.left").frame(width: unit * 1.3)
                    }
                    // 123 and the emoji key share two and a half pitches, as return does.
                    HStack(spacing: gap) {
                        keyCap { Text("123").font(.system(size: 15)) }.frame(width: (unit + gap) * 1.25 - gap)
                        functionKey("face.smiling").frame(width: (unit + gap) * 1.25 - gap)
                        keyCap { EmptyView() }
                        functionKey("return").frame(width: (unit + gap) * 2.5 - gap)
                    }
                }
                .padding(.horizontal, Self.side)
                if showsGlobe {
                    HStack {
                        Image(systemName: "globe")
                        Spacer()
                        Image(systemName: "mic")
                    }
                    .font(.system(size: 20))
                    .foregroundStyle(Self.label)
                    .padding(.horizontal, 22)
                    .frame(height: 38)
                } else {
                    Spacer().frame(height: 8)
                }
            }
        }
        .frame(height: 44 + 4 * keyHeight + 3 * rowGap + (showsGlobe ? 38 : 8))
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Self.backdrop))
        .animation(.easeInOut(duration: 0.25), value: state)
    }

    private static let side: CGFloat = 6.5
    /// The keyboard's 11 pt between 42 pt keys, scaled with the keys.
    private var rowGap: CGFloat { (keyHeight * 11 / 42).rounded() }

    private var recordingSeconds: Int? {
        if case .recording(let seconds) = state { return seconds }
        return nil
    }

    @ViewBuilder private var suggestionRow: some View {
        Group {
            if let seconds = recordingSeconds {
                HStack(spacing: 8) {
                    pill(fill: Self.key) { Image(systemName: "xmark").foregroundStyle(Self.label) }
                    Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
                        .font(.system(size: 15, weight: .semibold).monospacedDigit())
                        .foregroundStyle(Self.label)
                        .contentTransition(.numericText())
                        .frame(maxWidth: .infinity)
                    pill(fill: Self.recordingRed) { Image(systemName: "stop.fill").foregroundStyle(.white) }
                }
                .background(RecordingGlow(color: Self.recordingRed))
                .background(Capsule().fill(Color(.secondarySystemFill)))
                .clipShape(Capsule())
                .transition(.opacity)
            } else if state == .writing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Writing…").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Capsule().fill(Color(.secondarySystemFill)))
                .transition(.opacity)
            } else {
                HStack(spacing: 6) {
                    pill(fill: Self.key, shadow: true) {
                        Image(systemName: "arrowtriangle.left.and.line.vertical.and.arrowtriangle.right.fill").foregroundStyle(Self.label)
                    }
                    pill(fill: Self.key, shadow: true) { Image(systemName: "text.insert").foregroundStyle(Self.label) }
                    HStack(spacing: 0) {
                        ForEach(["I", "The", "I’m"], id: \.self) { word in
                            if word != "I" { Rectangle().fill(Self.stripText.opacity(0.15)).frame(width: 1, height: 18) }
                            Text(word).font(.system(size: 15)).foregroundStyle(Self.stripText).frame(maxWidth: .infinity)
                        }
                    }
                    pill(fill: Self.accent) { TalkMark(height: 20).foregroundStyle(.white) }
                        .scaleEffect(state == .pressing ? 0.97 : 1)
                        .overlay(TouchDot(visible: state == .pressing, size: 40))
                }
                .transition(.opacity)
            }
        }
        .frame(height: 34)
        .padding(.horizontal, 6)
    }

    /// Cancel and Stop are 15 pt bold, the shortcut icons 16 pt semibold.
    private func pill<Label: View>(fill: Color, shadow: Bool = false, @ViewBuilder label: () -> Label) -> some View {
        label()
            .font(.system(size: shadow ? 16 : 15, weight: shadow ? .semibold : .bold))
            .frame(width: 44, height: 34)
            .background(Capsule().fill(fill).shadow(color: .black.opacity(shadow ? 0.28 : 0), radius: 0, y: 1))
    }

    private func letterRow(_ letters: [String], unit: CGFloat, gap: CGFloat) -> some View {
        HStack(spacing: gap) {
            ForEach(letters, id: \.self) { letter in
                keyCap { Text(letter).font(.system(size: 21)) }.frame(width: unit)
            }
        }
    }

    private func functionKey(_ symbol: String) -> some View {
        keyCap { Image(systemName: symbol).font(.system(size: 16)) }
    }

    private func keyCap<Label: View>(@ViewBuilder label: () -> Label) -> some View {
        RoundedRectangle(cornerRadius: 7.9, style: .continuous)
            .fill(Self.key)
            .shadow(color: .black.opacity(0.28), radius: 0, y: 1)
            .overlay(label().foregroundStyle(Self.label))
            .frame(height: keyHeight)
    }
}

/// The recording row's glow (the keyboard's `LevelGlow`): a red fill rising
/// from the bottom as loud as the voice, here a made-up voice, newest on the
/// right, so it moves leftward as the real one does.
private struct RecordingGlow: View {
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            GlowCurve(time: reduceMotion ? 0 : t)
                .fill(LinearGradient(colors: [color.opacity(0.6), color.opacity(0.18)], startPoint: .bottom, endPoint: .top))
                .blur(radius: 2)
                // A bright bottom edge reads as a divider, so it feathers out.
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.84),
                                             .init(color: .clear, location: 1)],
                                     startPoint: .top, endPoint: .bottom))
        }
        .accessibilityHidden(true)
    }

    private struct GlowCurve: Shape {
        let time: Double

        func path(in rect: CGRect) -> Path {
            let count = max(2, Int(rect.width / 8) + 1)
            let step = rect.width / CGFloat(count - 1)
            let points = (0..<count).map { index -> CGPoint in
                let x = Double(index) * 0.45 + time * 2.2
                let level = max(0, min(1, 0.35 + 0.3 * sin(x) + 0.2 * sin(x * 2.3 + 1)))
                return CGPoint(x: CGFloat(index) * step, y: rect.maxY - rect.height * (0.08 + 0.92 * level))
            }
            var path = Path()
            path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
            path.addLine(to: points[0])
            for index in 1..<points.count {
                let previous = points[index - 1], point = points[index]
                path.addQuadCurve(to: CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2), control: previous)
            }
            path.addLine(to: points[points.count - 1])
            path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            path.closeSubpath()
            return path
        }
    }
}
