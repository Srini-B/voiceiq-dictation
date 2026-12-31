import Combine
import SwiftUI
import UIKit
import VoiceIQBridge

/// Hex's QWERTY keyboard with VoiceiQ's shortcuts in its suggestion row: cursor
/// control and Paste last at the left end, Dictate (handing off to the app) at the
/// right, suggestions between them. While a dictation runs, VoiceiQ's recording
/// strip takes the whole row; cursor control swaps the keys for the edit panel.
struct KeyboardView: View {
    @ObservedObject var model: KeyboardModel
    @ObservedObject var offer: DictionaryOffer
    @ObservedObject var editor: EditController
    @ObservedObject var typing: TypingBridge
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var editOpen = false

    private var compact: Bool { verticalSizeClass == .compact }

    /// Recording, or writing the text while the app is running.
    private var isLive: Bool {
        model.hasFullAccess && !model.needsAppToFinish &&
            (model.phase == .recording || model.phase == .processing || model.draftPreview != nil)
    }

    private var showingEdit: Bool { editOpen && !isLive }

    private var showsOffer: Bool {
        offer.feedback != nil || offer.offer(selection: editor.selection) != nil
    }

    /// VoiceiQ shows something of its own where Hex's suggestions are.
    private var coversSuggestions: Bool {
        isLive || showingEdit || model.needsAppToFinish || model.notice != nil || model.draftFeedback != nil || showsOffer
    }

    var body: some View {
        let row = typing.stripRow
        ZStack(alignment: .topLeading) {
            HexKeyboardRepresentable(bridge: typing)
                .opacity(showingEdit ? 0 : 1)
                .allowsHitTesting(!showingEdit)
                .accessibilityHidden(showingEdit)

            if showingEdit {
                editSurface
                    .padding(.top, row.maxY)
            }

            if row.height > 0, !typing.emojiOpen {
                suggestionRow
                    .frame(width: row.width, height: row.height)
                    .padding(.leading, row.minX)
                    .padding(.top, row.minY)
            }

            if let preview = typing.deletePreview {
                // Catch additional fingers over the shortcuts and globe too. The first
                // touch stays with the UIKit plane until lift or system cancellation.
                Color.clear.contentShape(Rectangle()).onTapGesture {}
                // Opaque and clipped, never faded: the ruler grows out of Delete and
                // retracts into it, so the keys never show through it. Only showing and
                // hiding animate; the slide under the finger follows it unanimated. The
                // z-index keeps the outgoing ruler above the keys until it is gone.
                // Each slide gets its own ruler, and the caret waits until it is drawn.
                DeleteRuler(preview: preview)
                    .padding(.leading, preview.row.minX)
                    .padding(.top, preview.row.minY)
                    .onAppear { typing.deleteRulerAppeared(preview.slide) }
                    .transition(.asymmetric(
                        insertion: RulerReveal.from(preview.keyWidth, in: preview.row)
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.12)),
                        removal: RulerReveal.from(0, in: preview.row)
                            .animation(reduceMotion ? nil : .easeIn(duration: 0.1))
                    ))
                    .zIndex(1)
                    .id(preview.slide)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onChange(of: model.phase) { _, new in
            if new == .starting || new == .recording || new == .processing { editOpen = false }
        }
        .onChange(of: coversSuggestions, initial: true) { _, covered in
            typing.setSuggestionsHidden(covered)
        }
    }

    @ViewBuilder private var suggestionRow: some View {
        if let preview = typing.deletePreview {
            DeletePreviewStrip(suffix: preview.suffix, width: typing.stripRow.width)
                .environment(\.colorScheme, preview.dark ? .dark : .light)
                .onAppear { typing.setDeleteStripMounted(true, slide: preview.slide) }
                .onDisappear { typing.setDeleteStripMounted(false, slide: preview.slide) }
                .id(preview.slide)
                .transition(.identity)
                .transaction { $0.animation = nil }
        } else if isLive {
            RecordingStrip(model: model, compact: compact, buttonHeight: buttonHeight)
                .frame(height: buttonHeight)
                .frame(maxHeight: .infinity)
        } else {
            HStack(spacing: 0) {
                HStack(spacing: TypingBridge.buttonGap) {
                    ShortcutIconButton(
                        systemImage: showingEdit ? "keyboard" : Self.cursorSymbol,
                        label: showingEdit ? "Keyboard" : "Cursor control",
                        active: showingEdit,
                        height: buttonHeight
                    ) {
                        editOpen.toggle()
                    }
                    // The cursor page has its own Paste last key.
                    if typing.pasteInRow, !showingEdit {
                        ShortcutIconButton(systemImage: Self.pasteLastSymbol, label: "Paste last dictation", height: buttonHeight) {
                            model.pasteLast()
                        }
                    }
                }
                .frame(width: TypingBridge.leadingEnd(pasteInRow: typing.pasteInRow && !showingEdit), alignment: .leading)

                // Clear, so touches between the ends reach Hex's suggestions underneath.
                ZStack { Color.clear; centerSlot }
                    .frame(maxWidth: .infinity)

                DictateButton(
                    phase: model.phase,
                    waiting: model.waitingForApp,
                    hasFullAccess: model.hasFullAccess,
                    height: buttonHeight,
                    action: model.micTapped
                )
                .frame(width: TypingBridge.trailingEnd, alignment: .trailing)
            }
        }
    }

    /// The caret between two arrows: moving the cursor, not formatting text.
    static let cursorSymbol = "arrowtriangle.left.and.line.vertical.and.arrowtriangle.right.fill"
    /// Text going in at the caret: the last dictation again (the cursor page's Paste is a clipboard).
    static let pasteLastSymbol = "text.insert"

    /// As tall as Hex's suggestion capsule, so the row reads as one bar.
    private var buttonHeight: CGFloat {
        min(compact ? 30 : 34, max(24, typing.stripRow.height - 8))
    }

    @ViewBuilder private var centerSlot: some View {
        if model.needsAppToFinish {
            Button("Open VoiceiQ to finish", action: model.micTapped)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(KeyboardPalette.accent)
                .lineLimit(1)
                .buttonStyle(.plain)
        } else if let feedback = model.draftFeedback {
            DraftFeedbackLabel(feedback: feedback)
        } else if let notice = model.notice {
            Text(notice.text)
                .font(.caption.weight(.medium))
                .foregroundStyle(notice.isProblem ? KeyboardPalette.recording : Color.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 6)
        } else if showsOffer, !showingEdit {
            DictionaryOfferChip(offer: offer, selection: editor.selection)
        }
    }

    /// Three rows of one height with one gap between them, over the keys' width.
    private var editSurface: some View {
        VStack(spacing: compact ? 8 : 12) {
            EditPanel(editor: editor, pasteLast: model.pasteLast, pasteLastSymbol: Self.pasteLastSymbol)
            editBottomRow
        }
        .padding(.horizontal, typing.stripRow.minX)
        .padding(.top, compact ? 4 : 8)
        .padding(.bottom, compact ? 4 : 8)
    }

    private var editBottomRow: some View {
        HStack(spacing: 6) {
            if model.showsGlobeKey {
                GlobeKey(controller: model.controller).frame(width: 44)
            }
            // Blank, as the letter pages' space bar is.
            KeyCap(title: "", label: "space") { editor.type(" ", as: .typing) }
            RepeatingKey(action: editor.deleteBackward).frame(width: 52)
            KeyCap(systemImage: "return", label: "Return") { editor.type("\n", as: .typing) }
                .frame(width: 52)
        }
        .frame(maxHeight: .infinity)
    }
}

private struct DeleteRuler: View {
    let preview: TypingBridge.DeletePreview

    var body: some View {
        let blue = Color(red: 0.12, green: 0.44, blue: 1)
        let cap = RoundedRectangle(cornerRadius: preview.radius)
        ZStack(alignment: .trailing) {
            Canvas { context, size in
                let bounds = CGRect(origin: .zero, size: size)
                let center = size.width - preview.offset - preview.keyWidth / 2
                let track = preview.dark ? Color(white: 0.24) : Color(red: 0.80, green: 0.82, blue: 0.84)
                let trail = preview.dark ? Color(red: 0.14, green: 0.26, blue: 0.46) : Color(red: 0.80, green: 0.87, blue: 1)
                context.fill(Path(bounds), with: .color(track))
                context.fill(Path(bounds.divided(atDistance: center, from: .minXEdge).remainder), with: .color(trail))
                let spacing = max(10, size.height / 2)
                for i in 1...max(1, Int(size.width / spacing)) {
                    let x = size.width - CGFloat(i) * spacing
                    let major = i.isMultiple(of: 4)
                    let height = size.height * (major ? 0.37 : 0.18)
                    let width: CGFloat = major ? 1.6 : 1
                    let tick = CGRect(x: x - width / 2, y: (size.height - height) / 2, width: width, height: height)
                    let ink: Color = x > center ? (preview.dark ? .cyan : .blue) : (preview.dark ? .white : .black)
                    context.fill(Path(roundedRect: tick, cornerRadius: 1), with: .color(ink.opacity(x > center ? 0.6 : 0.32)))
                }
            }
            .clipShape(cap)
            Image(systemName: "delete.left")
                .font(.system(size: min(19, preview.row.height * 0.49)))
                .foregroundStyle(.white)
                .frame(width: preview.keyWidth, height: preview.row.height)
                .background(cap.fill(blue))
                .shadow(color: .black.opacity(0.22), radius: 2, y: 1)
                .offset(x: -preview.offset)
        }
        .frame(width: preview.row.width, height: preview.row.height)
        .background(Color(uiColor: FullKeyboardPalette(isDark: preview.dark).backdrop).padding(-2))
        .allowsHitTesting(false)
    }
}

/// Shows the ruler from the row's trailing end, where Delete sits, across `progress` of
/// the rest of the row; everything left of that edge is cut off, not faded.
private struct RulerReveal: ViewModifier, Animatable {
    let row: CGRect
    /// Width shown at progress 0.
    let from: CGFloat
    var progress: CGFloat

    nonisolated var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    /// Between `width` at Delete's end of the row and the whole row.
    static func from(_ width: CGFloat, in row: CGRect) -> AnyTransition {
        .modifier(
            active: RulerReveal(row: row, from: width, progress: 0),
            identity: RulerReveal(row: row, from: width, progress: 1)
        )
    }

    func body(content: Content) -> some View {
        let width = from + (row.width - from) * progress
        // A little past the row, so the backdrop and the cap's shadow stay whole. The
        // margin shrinks with the width, so the last sliver animates out to nothing.
        let margin = min(4, max(0, width))
        let shown = width > 0
            ? CGRect(x: row.maxX - width, y: row.minY, width: width, height: row.height).insetBy(dx: -margin, dy: -4)
            : .zero
        content.clipShape(Path(shown))
    }
}

private struct ShortcutIconButton: View {
    let systemImage: String
    let label: String
    var active = false
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? KeyboardPalette.onAccent : Color.primary)
                .frame(width: TypingBridge.buttonWidth, height: height)
                .background(Capsule().fill(active ? KeyboardPalette.accent : KeyboardPalette.key))
                .shadow(color: .black.opacity(active ? 0 : 0.28), radius: 0, y: 1)
        }
        .buttonStyle(MicBarButtonStyle())
        .accessibilityLabel(label)
    }
}

/// VoiceiQ's blue pill with its mark: opens the app to dictate (or its setup without
/// Full Access); a spinner while the app starts or writes the text.
private struct DictateButton: View {
    let phase: SessionSnapshot.Phase
    let waiting: Bool
    let hasFullAccess: Bool
    let height: CGFloat
    let action: () -> Void

    private var writing: Bool { hasFullAccess && phase == .processing }
    private var starting: Bool { hasFullAccess && (phase == .starting || (waiting && phase != .recording)) }

    var body: some View {
        Button(action: action) {
            Group {
                if writing || starting {
                    ProgressView()
                        .controlSize(.small)
                        .tint(writing ? KeyboardPalette.accent : KeyboardPalette.onAccent)
                } else {
                    // VoiceiQ's mark listens; the waveform in front of its face says "speak".
                    // Four 2 pt bars: SF's waveform has 1 pt strokes that blur on the pill.
                    let mark = min(20, height - 12)
                    HStack(spacing: 3) {
                        HStack(alignment: .center, spacing: 1.5) {
                            ForEach([0.4, 0.8, 0.55, 0.3], id: \.self) { share in
                                Capsule().frame(width: 2, height: (mark * share).rounded())
                            }
                        }
                        Image("DictateMark")
                            .resizable()
                            .scaledToFit()
                            .frame(height: mark)
                    }
                    // The mark faces left in every language: the waveform stays in front of its face.
                    .environment(\.layoutDirection, .leftToRight)
                }
            }
            .foregroundStyle(KeyboardPalette.onAccent)
            .frame(width: TypingBridge.buttonWidth, height: height)
            .background(Capsule().fill(writing ? Color(.secondarySystemFill) : KeyboardPalette.accent))
        }
        .buttonStyle(MicBarButtonStyle())
        .accessibilityLabel(writing ? "Writing" : starting ? "Starting" : hasFullAccess ? "Dictate" : "Allow Full Access to dictate")
    }
}

/// Stands in for the suggestion row while a dictation runs: Cancel at the
/// left end, VoiceiQ's live waveform (`LevelWave`) and the elapsed time
/// between, Stop at the right end, where the row's shortcuts sit otherwise.
/// While the text is written: a spinner and "Writing…", or the writing crest
/// when the transcript is already in the field as a draft.
private struct RecordingStrip: View {
    @ObservedObject var model: KeyboardModel
    let compact: Bool
    let buttonHeight: CGFloat

    var body: some View {
        if model.phase == .recording {
            HStack(spacing: VQ.Spacing.xs) {
                PillButton(
                    systemImage: "xmark",
                    label: "Cancel",
                    fill: KeyboardPalette.key,
                    foreground: .primary,
                    height: buttonHeight,
                    action: model.cancelTapped
                )
                // The key's edge, as on the cursor-control key Cancel stands in for.
                .shadow(color: .black.opacity(0.28), radius: 0, y: 1)
                if model.draftPreview != nil || model.draftFeedback != nil {
                    progress
                } else {
                    LevelWave()
                        .padding(.vertical, compact ? 4 : 5)
                        .frame(maxWidth: .infinity)
                }
                if let started = model.snapshot.recordingStartedAt {
                    ElapsedTime(since: started)
                        .font(.system(size: compact ? 14 : 15, weight: .medium).monospacedDigit())
                        .foregroundStyle(VQ.Colors.ink2)
                }
                PillButton(
                    systemImage: "stop.fill",
                    label: "Done",
                    // recordFill: a white glyph on record red read 3:1 in dark.
                    fill: VQ.Colors.recordFill,
                    foreground: .white,
                    height: buttonHeight,
                    action: model.micTapped
                )
            }
            // Cancel at the left end and Stop at the right in every language.
            .environment(\.layoutDirection, .leftToRight)
        } else {
            HStack(spacing: VQ.Spacing.xs) {
                progress
                DictateButton(phase: model.phase == .processing ? .warm : model.phase,
                              waiting: model.waitingForApp, hasFullAccess: model.hasFullAccess,
                              height: buttonHeight, action: model.micTapped)
                    .disabled(model.waitingForApp || model.phase == .starting)
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 4) {
            if let preview = model.draftPreview {
                WritingCrest()
                Text(preview)
                    .underline(color: KeyboardPalette.accent)
                    .font(.system(size: 13, weight: .medium))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Draft: \(preview)")
            } else if model.phase == .processing {
                ProgressView().controlSize(.small)
                if model.draftFeedback == nil {
                    Text("Writing…").font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                }
            }
            if let feedback = model.draftFeedback {
                DraftFeedbackLabel(feedback: feedback)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

/// A keyboard can't draw in the host field or style its committed text.
private struct DraftFeedbackLabel: View {
    let feedback: KeyboardModel.DraftFeedback

    var body: some View {
        HStack(spacing: 4) {
            if feedback.confirmed {
                Image(systemName: "checkmark").foregroundStyle(KeyboardPalette.accent)
            }
            Text(feedback.document == nil ? feedback.text : "Final: \(feedback.text)")
                .font(.system(size: 12, weight: .medium))
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(KeyboardPalette.accent.opacity(feedback.document == nil ? 0 : 0.18), in: RoundedRectangle(cornerRadius: 7))
        .frame(maxWidth: .infinity)
    }
}

/// Minutes and seconds since the dictation began, counted on a timer, as the
/// strip's other live views are.
private struct ElapsedTime: View {
    let since: Date
    @State private var now = Date()
    private let clock = Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()

    var body: some View {
        let seconds = max(0, Int(now.timeIntervalSince(since)))
        Text(Duration.seconds(seconds).formatted(.time(pattern: .minuteSecond)))
            .onReceive(clock) { now = $0 }
    }
}

/// The transcript is in the field as a draft and the writing model rewrites
/// it: one crest sweeps across five bars, left to right, like a pen passing
/// over the line (the Mac pill's writing state), in the keyboard's accent.
/// A timer, not a `TimelineView`, for the reason `LevelWave` gives.
private struct WritingCrest: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var started = Date()
    @State private var now = Date()
    private let clock = Timer.publish(every: 1.0 / 30, on: .main, in: .common).autoconnect()

    var body: some View {
        let time = now.timeIntervalSince(started)
        HStack(alignment: .center, spacing: 2) {
            ForEach(0..<5, id: \.self) { index in
                let lift = reduceMotion ? 0.3 : crest(index: index, time: time)
                Capsule()
                    .fill(KeyboardPalette.accent.opacity(0.45 + 0.55 * lift))
                    .frame(width: 3, height: 5 + 13 * lift)
            }
        }
        .frame(height: 18)
        .onReceive(clock) { date in if !reduceMotion { now = date } }
        .accessibilityHidden(true)
    }

    /// 0…1: the crest travels across the bars every 0.9 s, with a beat of
    /// rest before the next.
    private func crest(index: Int, time: TimeInterval) -> Double {
        let position = (time / 0.9).truncatingRemainder(dividingBy: 1) * 7 - 1
        let distance = Double(index) - position
        return exp(-distance * distance / 0.9)
    }
}

/// Cancel and Done: the same size as the Dictate pill they stand in for.
private struct PillButton: View {
    let systemImage: String
    let label: String
    let fill: Color
    let foreground: Color
    let height: CGFloat
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(foreground)
                .frame(width: TypingBridge.buttonWidth, height: height)
                .background(Capsule().fill(fill))
        }
        .buttonStyle(MicBarButtonStyle())
        .accessibilityLabel(label)
    }
}

private struct MicBarButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.97 : 1)
    }
}
