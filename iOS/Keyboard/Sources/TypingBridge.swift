import OSLog
import SwiftUI
import UIKit
import VoiceIQBridge

/// Owns Hex's `FullKeyboardView` and connects it to VoiceiQ's `EditController`,
/// `KeyboardModel`, and `UIInputViewController`.
@MainActor
final class TypingBridge: ObservableObject {
    @Published var compact = false
    /// Hex's suggestion row in the keyboard, between the keys' outer edges (VoiceiQ's
    /// buttons sit at its ends), and whether the emoji panel is up.
    @Published private(set) var stripRow: CGRect = .zero
    @Published private(set) var deletePreview: DeletePreview?

    struct DeletePreview {
        /// One per slide, so each slide's ruler appears afresh (`deleteRulerAppeared`).
        let slide: Int
        let row: CGRect
        let keyWidth: CGFloat
        let offset: CGFloat
        let radius: CGFloat
        let dark: Bool
        let suffix: Substring
    }
    @Published private(set) var emojiOpen = false
    /// Paste last sits beside cursor control, except while a suggestion too long for its
    /// slot shows: then the row keeps one button at its left end (Paste last moves to the
    /// cursor page), so the words get the room.
    @Published private(set) var pasteInRow = true

    /// Every button in the row (cursor control, Paste last, Dictate, recording's Cancel and
    /// Done) is this wide, as tall as Hex's suggestion capsule.
    static let buttonWidth: CGFloat = 44
    static let buttonGap: CGFloat = 6

    /// Room at the suggestion row's ends; `KeyboardView` lays its buttons out in exactly this room.
    var leadingEnd: CGFloat { Self.leadingEnd(pasteInRow: pasteInRow) }
    static let trailingEnd: CGFloat = buttonWidth + buttonGap

    static func leadingEnd(pasteInRow: Bool) -> CGFloat {
        (pasteInRow ? 2 * buttonWidth + buttonGap : buttonWidth) + buttonGap
    }

    weak var controller: UIInputViewController?
    weak var editor: EditController?
    var onPreferredHeightChange: (() -> Void)?

    let dictation = KeyboardViewModel()
    let learning = DictationLearning()
    private(set) var keyboard: FullKeyboardView?
    /// The slide whose ruler shows, its number, and the wait for the ruler's first frames
    /// before the caret may move (`deleteRulerAppeared`).
    private weak var previewSlide: DeleteRulerSwipe?
    private var previewCount = 0
    private var rulerFrames: CADisplayLink?
    /// UIKit refreshes synchronously, but SwiftUI removes the strip on its next pass.
    /// Track mounts separately: two quick drags can swap strips in either callback order.
    private var mountedDeleteStrips: Set<Int> = []
    /// VoiceiQ shows its own content in the suggestion row; Hex shows its strip again after
    /// the emoji panel or a selection, so this is applied again each time the strip refreshes.
    private var suggestionsHidden = false
    private var lexiconEntries: [(userInput: String, documentText: String)] = []
    /// The words Hex's strip shows now, and where Paste last is headed (applied on the next
    /// run-loop turn, see `fitEnds`).
    private var stripWords: [String] = []
    private var pasteTarget = true

    var proxy: UITextDocumentProxy? { controller?.textDocumentProxy }
    /// The text before the cursor with a held draft in it, nil without one
    /// (`KeyboardModel.textBeforeWithDraft`).
    var textBeforeWithDraft: (() -> String?)?

    /// The whole keyboard's height: Hex's suggestion row and keys (and the emoji search lift).
    var keysHeight: CGFloat {
        keyboard?.preferredHeight ?? KeyboardLayout.height(
            for: compact ? .landscape : .portrait,
            numberRow: FullKeyboardSettings().numberRow
        )
    }

    func makeKeyboard() -> FullKeyboardView {
        if let keyboard { return keyboard }
        KeyboardLayout.reservedStripEnds = (leadingEnd, Self.trailingEnd)
        let view = FullKeyboardView(model: dictation, target: WeakTextTarget(self))
        view.hostController = controller
        view.languageOverride = .english
        view.letterLayoutOverride = .qwerty
        view.hexPlacementOverride = .hidden
        view.hexKey.removeFromSuperview()
        view.engine.canMoveDeleteCursor = { [weak self] in
            guard let self else { return false }
            return self.textBeforeWithDraft?() == nil && self.editor?.holdsEdits?() != true
                && self.editor?.markedTextThisTurn?() != true
        }
        // KeyboardView draws the ruler and reports it (`deleteRulerAppeared`).
        view.plane.deletePreviewDrawsLater = true
        view.plane.onDeletePreview = { [weak self, weak view] slide in
            guard let self else { return }
            guard let view, let slide, let key = view.engine.layout.key(.delete) else {
                self.rulerFrames?.invalidate()
                self.rulerFrames = nil
                self.previewSlide = nil
                self.deletePreview = nil
                self.applySuggestionsHidden()
                return
            }
            if slide !== self.previewSlide {
                self.previewSlide = slide
                self.previewCount += 1
            }
            let layout = view.engine.layout
            let row = layout.keys.filter { $0.row == key.row }.reduce(key.frame) { $0.union($1.frame) }
            self.deletePreview = DeletePreview(
                slide: self.previewCount,
                row: view.plane.convert(row, to: view), keyWidth: key.frame.width,
                offset: min(slide.distance, row.width - key.frame.width),
                radius: layout.metrics.cornerRadius, dark: view.plane.palette.isDark,
                suffix: slide.shownSuffix
            )
            self.applySuggestionsHidden()
        }
        view.allowsHaptics = { [weak self] in
            self?.controller?.hasFullAccess == true && FullKeyboardSettings().haptics
        }
        view.onPreferredHeightChange = { [weak self] in self?.onPreferredHeightChange?() }
        view.onTextEdit = { [weak self] in
            self?.editor?.syncSelection()
            self?.observeDictation(fromKeys: true)
        }
        view.onUndoDictation = { [weak self] in
            self?.editor?.resetUndo()
            self?.learning.undone()
        }
        // A return key labelled Send ends the dictation's edit window: what is there is sent.
        view.onReturnKey = { [weak self] in
            guard let self, self.proxy?.returnKeyType == .send else { return }
            self.learning.finish(self.learningContext, in: self.documentIdentifier)
        }
        view.onStripRowLayout = { [weak self] row, emojiOpen in
            guard let self else { return }
            let widthChanged = self.stripRow.width != row.width
            if self.stripRow != row { self.stripRow = row }
            if self.emojiOpen != emojiOpen { self.emojiOpen = emojiOpen }
            // Rotation, or the first layout: the same words may need the room now, or no longer.
            if widthChanged { self.fitEnds(to: self.stripWords) }
        }
        view.onStripSuggestions = { [weak self] words in
            self?.applySuggestionsHidden()
            self?.stripWords = words
            self?.fitEnds(to: words)
        }
        self.keyboard = view
        applySuggestionsHidden()
        view.prepareForField()
        applyLexicon()
        return view
    }

    func appeared() {
        // Shared by every keyboard instance in the process: put back this one's ends.
        KeyboardLayout.reservedStripEnds = (leadingEnd, Self.trailingEnd)
        refreshHostTraits()
        keyboard?.prepareForField()
        applyLexicon()
    }

    func didAppear() {
        refreshHostTraits()
        keyboard?.keyboardDidAppear()
        keyboard?.textDidChange()
    }

    /// Smart context autocorrect, as Hex's `KeyboardViewController.syncTypingLM` does it: once
    /// the keys are up, with Full Access (the model is in the App Group, where the app put it),
    /// on an iPhone that runs it. `KeyboardNeuralLM` loads it off the main thread only if memory
    /// allows (`TypingLMBudget`), and is a no-op when it is loaded or was set aside; the keys
    /// type as before until it answers. VoiceiQ's keyboard never records, so it never has to
    /// step aside for a dictation.
    func loadTypingModel() {
        guard controller?.hasFullAccess == true, TypingLMHardwareGate.isEligible(),
              FullKeyboardSettings().smartContextAutocorrect else { return }
        let model = KeyboardNeuralLM.shared
        // Removed in the app: let it go.
        if TypingLMModelStore.installed() == nil {
            if model.status != .unloaded { model.unload() }
            Self.seenInstall = nil
            return
        }
        // Installed again since this process last looked (Remove, then Download): a load it
        // set aside, or one still running, was for the old copy, so it is forgotten. The same
        // copy stays set aside.
        let marker = TypingLMModelStore.directory.appendingPathComponent(TypingLMModelStore.completeMarker)
        let installedAt = (try? FileManager.default.attributesOfItem(atPath: marker.path))?[.modificationDate] as? Date
        if installedAt != Self.seenInstall {
            // A load still running may be of the old copy too: it goes, and the new one loads.
            switch model.status {
            case .unavailable, .loading: model.unload()
            default: break
            }
            Self.seenInstall = installedAt
        }
        model.setLog {
            Self.typingModelLog.notice("\($0, privacy: .public)")
            DebugLog.write(level: "info", category: "keyboard-launch", $0)
        }
        model.warmUp()
    }

    /// When the installed model's folder was marked complete, as this process last saw it.
    private static var seenInstall: Date?

    /// The model's load and memory notes (no text), for the memory check and a device's Console.
    private nonisolated static let typingModelLog = Logger(subsystem: "io.blue.voiceiq.ios.keyboard", category: "typing-model")

    func refreshHostTraits() {
        dictation.needsGlobeKey = controller?.needsInputModeSwitchKey ?? true
        dictation.hasFullAccess = controller?.hasFullAccess ?? false
    }

    /// `fromKeys`: this keyboard made the change, not the app.
    func textDidChange(fromKeys: Bool = false) {
        keyboard?.textDidChange()
        observeDictation(fromKeys: fromKeys)
    }

    /// The keyboard marked or changed a draft itself, which the host doesn't
    /// report: the keys read the text again (Shift, suggestions). Not an edit
    /// to the dictation before it.
    func draftChanged() {
        keyboard?.textDidChange()
    }

    /// A dictation is about to be typed through `EditController`, whose edit callback
    /// would otherwise show its text to the dictation before it as an edit.
    func willInsertDictation() {
        // The strip has its own Undo, separate from the edit panel. A
        // second, unverified copy of identical words can match the first.
        keyboard?.hideUndo()
        learning.willInsert(learningContext, in: documentIdentifier)
    }

    func didInsertDictation(_ text: String, before: String, after: String) {
        keyboard?.didInsertDictation(text, before: before, after: after)
        learning.inserted(text, before: .init(before: before, after: after, hasText: !(before + after).isEmpty),
                          after: editContext, in: documentIdentifier, learns: learnsFromDictation)
    }

    /// While the text connection still reaches the field.
    func willDisappear() {
        learning.finish(learningContext, in: documentIdentifier)
    }

    // MARK: - Learning from fixes to dictations

    /// Dictations are followed, as in Hex, only in fields its journal may learn from: text
    /// and web search fields that allow autocorrect, never a secure or credential field.
    private var learnsFromDictation: Bool {
        TypingJournal.allows(field: KeyboardFieldRouting.route(for: keyboardType).field, target: self)
    }

    private var editContext: DictationLearning.Context {
        DictationLearning.context(before: proxy?.documentContextBeforeInput, selected: proxy?.selectedText,
                                  after: proxy?.documentContextAfterInput, hasText: proxy?.hasText ?? false)
    }

    /// The field's text for the tracker; nil once the field is one it may not read
    /// (it turned into a username or password field in the same input session).
    private var learningContext: DictationLearning.Context? {
        learnsFromDictation ? editContext : nil
    }

    private func observeDictation(fromKeys: Bool) {
        guard let context = learningContext else { return learning.finish(nil) }
        learning.observe(context, in: documentIdentifier, fromKeys: fromKeys)
    }

    func loadLexicon(_ lexicon: UILexicon) {
        lexiconEntries = lexicon.entries.map { ($0.userInput, $0.documentText) }
        applyLexicon()
    }

    /// Paste last leaves the row once a word would need type smaller than 13 pt to fit its
    /// slot beside both left buttons (a third of the room, less 3 pt a side): "Incomprehensible",
    /// not "Including". It comes back only between words (after a space, punctuation, a symbol
    /// or emoji), so the row doesn't change under the thumb at every letter.
    private func fitEnds(to words: [String]) {
        guard stripRow.width > 0 else { return }
        let slot = (stripRow.width - Self.leadingEnd(pasteInRow: true) - Self.trailingEnd) / 3 - 6
        let font = UIFont.systemFont(ofSize: 13)
        let long = words.contains { ($0 as NSString).size(withAttributes: [.font: font]).width > slot }
        var target = !long
        if target, !pasteTarget {
            let last = proxy?.documentContextBeforeInput?.last
            target = last.map { !($0.isLetter || $0.isNumber) } ?? true
        }
        guard target != pasteTarget else { return }
        pasteTarget = target
        // Hex refreshes its strip inside SwiftUI's layout pass, where a published change is
        // dropped: the latest target is applied on the next turn of the run loop.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pasteInRow != self.pasteTarget else { return }
            self.pasteInRow = self.pasteTarget
            KeyboardLayout.reservedStripEnds = (self.leadingEnd, Self.trailingEnd)
            self.keyboard?.setNeedsLayout()
        }
    }

    /// Hides Hex's suggestions while VoiceiQ shows something else in their row: the
    /// recording strip, a notice, the Dictionary offer or the edit panel.
    func setSuggestionsHidden(_ hidden: Bool) {
        suggestionsHidden = hidden
        applySuggestionsHidden()
    }

    func setDeleteStripMounted(_ mounted: Bool, slide: Int) {
        if mounted { mountedDeleteStrips.insert(slide) }
        else { mountedDeleteStrips.remove(slide) }
        applySuggestionsHidden()
    }

    private func applySuggestionsHidden() {
        guard let keyboard else { return }
        // Settle Undo dictation and its replacement words behind the preview.
        // Otherwise the chip is still fading across the new words on lift.
        let previewing = deletePreview != nil || !mountedDeleteStrips.isEmpty
        keyboard.stripView.holdsStill = previewing
        // The emoji panel and a two-thumb selection keep the strip hidden themselves while up.
        let hidden = suggestionsHidden || previewing
            || keyboard.emojiPanel != nil || keyboard.engine.selectionPresentation != nil
        if keyboard.stripView.isHidden != hidden { keyboard.stripView.isHidden = hidden }
    }

    /// Off screen: the emoji panel and its library go (`handleMemoryWarning` keeps them
    /// while the panel is up), and what Learn how I type and Adaptive touch hold is
    /// written out, since iOS may end the extension before it is shown again.
    func disappeared() {
        KeyboardNeuralLM.shared.clearPrefetch()
        keyboard?.keyboardDidDisappear()
        keyboard?.handleMemoryWarning()
        saveLearning()
    }

    func handleMemoryWarning() {
        // First, as in Hex: it is the cheapest of the keyboard's memory to load again.
        KeyboardNeuralLM.shared.handleMemoryWarning()
        keyboard?.handleMemoryWarning()
        saveLearning()
    }

    /// The journal (which since Hex `dd50a9f2` saves at most every 2 s off the main thread)
    /// and Adaptive touch (which writes on its own queue) are on disk when this returns, in
    /// case iOS ends the extension. Adaptive touch's write is one 1.7 KB file.
    private func saveLearning() {
        keyboard?.engine.journal?.flush()
        AdaptiveTouch.current?.save()
        AdaptiveTouch.waitForWrites()
    }

    private func applyLexicon() {
        guard let keyboard else { return }
        let dictionary = SharedStore.shared.dictionaryWords.filter { !$0.contains(" ") }.map { ($0, $0) }
        keyboard.engine.autocorrect.loadLexiconEntries(lexiconEntries + dictionary)
        keyboard.syncSettings()
        keyboard.engine.refreshSuggestions()
    }
}

extension TypingBridge: @MainActor KeyboardTextTarget {
    static let noAssistance: Set<UITextContentType> = [
        .oneTimeCode, .password, .newPassword, .creditCardNumber, .telephoneNumber, .postalCode,
    ]

    /// Hex plans its edits from this, so it has a held draft in it, and the
    /// edits waiting for the next turn (`EditController.projected`).
    var documentContextBeforeInput: String? {
        (textBeforeWithDraft?() ?? proxy?.documentContextBeforeInput).map { editor?.projected($0) ?? $0 }
    }
    var hasText: Bool { proxy?.hasText ?? false }
    var autocapitalizationType: UITextAutocapitalizationType? { proxy?.autocapitalizationType }
    /// `.no` also turns off Hex's typing journal (`TypingJournal.allows`).
    var autocorrectionType: UITextAutocorrectionType? {
        if proxy?.isSecureTextEntry == true { return .no }
        if let type = proxy?.textContentType ?? nil, Self.noAssistance.contains(type) { return .no }
        return proxy?.autocorrectionType
    }
    var keyboardType: UIKeyboardType? { proxy?.keyboardType }
    var returnKeyType: UIReturnKeyType? { proxy?.returnKeyType }
    var enablesReturnKeyAutomatically: Bool? { proxy?.enablesReturnKeyAutomatically }
    var keyboardAppearance: UIKeyboardAppearance? { proxy?.keyboardAppearance }
    var textContentType: UITextContentType? { proxy?.textContentType ?? nil }
    var isSecureTextEntry: Bool? { proxy?.isSecureTextEntry }
    var documentContextAfterInput: String? { proxy?.documentContextAfterInput }
    var selectedText: String? { proxy?.selectedText }
    var smartQuotesType: UITextSmartQuotesType? { proxy?.smartQuotesType }
    var smartDashesType: UITextSmartDashesType? { proxy?.smartDashesType }
    var documentIdentifier: UUID? { proxy.flatMap { TypingLogTraits.documentIdentifier(of: $0) } }

    func insertText(_ text: String) {
        if let editor {
            editor.typeFromKeyboard(text)
        } else {
            proxy?.insertText(text)
        }
    }

    func deleteBackward() {
        if let editor {
            editor.deleteFromKeyboard()
        } else {
            proxy?.deleteBackward()
        }
    }

    /// `KeyboardView` put the Delete ruler in its hierarchy. Two display frames later
    /// it has been on screen at offset zero, and the caret may follow the finger.
    /// `number` is the ruler's `DeletePreview.slide`: a ruler from an earlier slide
    /// that appears late releases nothing.
    func deleteRulerAppeared(_ number: Int) {
        guard number == previewCount, let slide = previewSlide else { return }
        rulerFrames?.invalidate()
        var frames = 0
        let ticker = FrameTicker { [weak self, weak slide] link in
            frames += 1
            guard frames >= 2 else { return }
            link.invalidate()
            guard let self, let slide else { return }
            self.rulerFrames = nil
            self.keyboard?.plane.deletePreviewDidAppear(slide)
        }
        let link = CADisplayLink(target: ticker, selector: #selector(FrameTicker.tick))
        link.add(to: .main, forMode: .common)
        rulerFrames = link
    }

    func adjustTextPosition(byCharacterOffset offset: Int) {
        if let editor, !editor.runsNow({ [weak self] in self?.adjustTextPosition(byCharacterOffset: offset) }) { return }
        proxy?.adjustTextPosition(byCharacterOffset: offset)
        editor?.cursorMovedExternally()
    }
}

/// A display link's target that runs a closure on each frame.
@MainActor
private final class FrameTicker: NSObject {
    private let onTick: @MainActor (CADisplayLink) -> Void
    init(_ onTick: @escaping @MainActor (CADisplayLink) -> Void) { self.onTick = onTick }
    @objc func tick(_ link: CADisplayLink) { onTick(link) }
}

struct HexKeyboardRepresentable: UIViewRepresentable {
    let bridge: TypingBridge

    func makeUIView(context: Context) -> FullKeyboardView {
        bridge.makeKeyboard()
    }

    func updateUIView(_ uiView: FullKeyboardView, context: Context) {}
}
