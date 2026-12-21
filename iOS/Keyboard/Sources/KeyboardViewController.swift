import SwiftUI
import UIKit
import VoiceIQBridge

class KeyboardViewController: UIInputViewController {
    private let created = CACurrentMediaTime()
    private var appearing: CFTimeInterval?
    private(set) var warmUp: Task<Void, Never>?
    var waitForWarmUp: @MainActor (TimeInterval) async throws -> Void = { delay in
        try await Task.sleep(for: .seconds(delay))
    }
    private var requestedLexicon = false
    private let model = KeyboardModel()
    private let dictionaryOffer = DictionaryOffer()
    private let editor = EditController()
    private let typing = TypingBridge()
    private var hosting: UIHostingController<KeyboardView>?
    private var backdrop: KeyboardBackdropView?
    private var height: NSLayoutConstraint?

    private static var onScreen = KeyboardsOnScreen()
    private static var lastKeyboardID = 0
    private let keyboardID: Int = {
        KeyboardViewController.lastKeyboardID += 1
        return KeyboardViewController.lastKeyboardID
    }()

    /// Adopts `UIInputViewAudioFeedback` on the root input view so `UIDevice.playInputClick()`
    /// plays system key clicks when enabled in iOS Settings.
    override func loadView() {
        logLaunch("load")
        super.loadView()
        let system = inputView
        let input = KeyboardInputView(frame: system?.frame ?? .zero, inputViewStyle: system?.inputViewStyle ?? .keyboard)
        input.allowsSelfSizing = system?.allowsSelfSizing ?? false
        input.autoresizingMask = system?.autoresizingMask ?? []
        input.translatesAutoresizingMaskIntoConstraints = system?.translatesAutoresizingMaskIntoConstraints ?? true
        inputView = input
        if viewIfLoaded !== input { view = input }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        model.controller = self
        model.editor = editor
        // A dictation, its draft and its result are the user moving on, as
        // a key is: the copied-text offer ends (`DictionaryOffer.willEdit`).
        // Drafts and results reach the field without `EditController`.
        model.onMicTapped = { [weak dictionaryOffer] in dictionaryOffer?.willEdit() }
        model.onWillInsertDictation = { [weak typing, weak dictionaryOffer] in
            dictionaryOffer?.willEdit()
            typing?.willInsertDictation()
        }
        model.onPoll = { [weak typing] in typing?.learning.tick() }
        model.onDidInsertDictation = { [weak typing] text, before, after in
            typing?.didInsertDictation(text, before: before, after: after)
        }
        model.onDraftChange = { [weak typing, weak dictionaryOffer] in
            dictionaryOffer?.willEdit()
            typing?.draftChanged()
        }
        editor.controller = self
        editor.onExternalEdit = { [weak typing] in typing?.textDidChange(fromKeys: true) }
        editor.willEdit = { [weak model, weak dictionaryOffer] in
            dictionaryOffer?.willEdit()
            model?.userWillEdit()
        }
        editor.markedTextThisTurn = { [weak model] in model?.markedTextThisTurn ?? false }
        editor.holdsEdits = { [weak model] in model?.checksDraft ?? false }
        typing.controller = self
        typing.editor = editor
        typing.textBeforeWithDraft = { [weak model] in model?.textBeforeWithDraft }
        typing.onPreferredHeightChange = { [weak self] in self?.updateHeight() }
        typing.dictation.onDictateTap = { [weak model] in model?.micTapped() }
        typing.dictation.onOpenURL = { [weak self] url in self?.openURL(url) }

        let hosting = UIHostingController(
            rootView: KeyboardView(model: model, offer: dictionaryOffer, editor: editor, typing: typing)
        )
        // Not clear: iOS drops a keyboard's touches that land on fully
        // transparent pixels, so taps between keys did nothing. 1% gray is
        // invisible.
        hosting.view.backgroundColor = UIColor(white: 0.5, alpha: 0.01)
        hosting.sizingOptions = []
        addChild(hosting)
        view.addSubview(hosting.view)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        let height = view.heightAnchor.constraint(equalToConstant: typing.keysHeight)
        height.priority = .defaultHigh
        height.isActive = true
        self.height = height
        hosting.didMove(toParent: self)
        self.hosting = hosting
        (inputView as? KeyboardInputView)?.noteHexSubview(hosting.view)

        registerForTraitChanges([UITraitVerticalSizeClass.self]) { (self: Self, _: UITraitCollection) in
            self.updateHeight()
        }
    }

    private func logLaunch(_ event: String) {
        guard DebugLog.isEnabled else { return }
        let now = CACurrentMediaTime()
        let memory = KeyboardNeuralLM.Memory.current()
        let elapsed = Int((now - (appearing ?? created)) * 1000)
        DebugLog.write(level: "info", category: "keyboard-launch",
                       "controller \(keyboardID) \(event) +\(elapsed)ms age \(Int((now - created) * 1000))ms footprint \(memory.footprint / 1024)KiB available \(memory.available / 1024)KiB")
    }

    func requestLexicon() {
        requestSupplementaryLexicon { @Sendable [weak self] lexicon in
            Task { @MainActor in
                guard let self else { return }
                guard self.warmUp != nil else {
                    self.requestedLexicon = false
                    return
                }
                self.typing.loadLexicon(lexicon)
                self.logLaunch("lexicon ready")
            }
        }
    }

    /// iOS keeps this controller's view alive after the controller goes,
    /// through the trait collection of the SwiftUI view inside it, so every
    /// dismissal left a whole keyboard behind (14 MB each) until iOS ended
    /// the extension and showed its own keyboard. Detaching it frees it.
    deinit {
        let id = keyboardID
        MainActor.assumeIsolated {
            KeyboardViewController.onScreen.disappeared(id)
            hosting?.view.removeFromSuperview()
            backdrop?.removeFromSuperview()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        appearing = CACurrentMediaTime()
        logLaunch("will appear")
        super.viewWillAppear(animated)
        HostAppResolver.keyboardWillAppear()
        // The keyboard may come back for another field: an earlier dictation settles on
        // where it was last seen, before the model types a result while appearing.
        typing.learning.finish(nil)
        // Before the model: a result it types while appearing keeps its undo step.
        editor.appeared()
        // Before the model: a result it types while appearing ends the copy offer.
        dictionaryOffer.appeared(hasFullAccess: hasFullAccess)
        model.appeared()
        typing.appeared()
        Self.onScreen.appeared(keyboardID, in: TypingLogTraits.documentIdentifier(of: textDocumentProxy))
        updateBackdrop()
        updateHeight()
    }

    private func updateHeight() {
        let compact = traitCollection.verticalSizeClass == .compact
        if typing.compact != compact { typing.compact = compact }
        let keys = typing.keysHeight
        if height?.constant != keys { height?.constant = keys }
    }

    /// Hex's keyboard learns its new orientation from its own traits, after this
    /// controller's trait change, so the height is checked again once it has laid out.
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        updateHeight()
    }

    override func didReceiveMemoryWarning() {
        logLaunch("memory warning")
        warmUp?.cancel()
        warmUp = nil
        super.didReceiveMemoryWarning()
        typing.handleMemoryWarning()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // The host connection exists now, so the globe answer is reliable.
        model.refreshHostTraits()
        typing.didAppear()
        updateHeight()
        // The window's system-gesture recognizers hold back touches near the
        // screen edges, so outer keys respond late (azooKey, giellakbd-ios).
        view.window?.gestureRecognizers?.forEach { $0.delaysTouchesBegan = false }
        editor.textChanged()
        dictionaryOffer.shown(in: textDocumentProxy)
        logLaunch("appeared")
        // Let the keys draw before UIKit builds the lexicon and checker. Sample
        // the typing model's memory budget on a later turn, after those allocations.
        warmUp?.cancel()
        warmUp = Task { [weak self, waitForWarmUp] in
            do {
                try await waitForWarmUp(KeyboardLaunchWork.afterFirstFrame)
                // A delay can finish before cancellation reaches the main actor.
                // Every replacement cancels its predecessor before taking its place.
                guard !Task.isCancelled, self?.warmUp != nil else { return }
                self?.warmUpSpelling()
                try await waitForWarmUp(KeyboardLaunchWork.optionalWorkDelay - KeyboardLaunchWork.afterFirstFrame)
                guard !Task.isCancelled, self?.warmUp != nil else { return }
                self?.warmUpModel()
            } catch { return }
        }
        #if DEBUG && targetEnvironment(simulator)
        DraftProbe.shared.attach(self, key: { [weak typing] in typing?.insertText($0) },
                                 backspace: { [weak typing] in typing?.deleteBackward() },
                                 mic: { [weak model] in model?.micTapped() })
        #endif
    }

    func warmUpModel() {
        logLaunch("model check")
        typing.loadTypingModel()
    }

    private func warmUpSpelling() {
        logLaunch("spelling")
        typing.keyboard?.warmUpTextCheckerAsync()
        if !requestedLexicon {
            requestedLexicon = true
            requestLexicon()
        }
    }

    /// Every globe touch, from the keys and the strip's chip, comes here:
    /// a held draft becomes plain on the touch's start (`willSwitchKeyboard`).
    override func handleInputModeList(from view: UIView, with event: UIEvent) {
        // On the touch's start, or its end if a draft landed while it was down.
        let phases = Set((event.allTouches ?? []).map(\.phase))
        if phases.contains(.began) {
            model.willSwitchKeyboard()
        } else if phases.contains(.ended) {
            model.willSwitchKeyboard(immediate: true)
        }
        super.handleInputModeList(from: view, with: event)
    }

    override func advanceToNextInputMode() {
        model.willSwitchKeyboard(immediate: true)
        super.advanceToNextInputMode()
    }

    override func viewWillDisappear(_ animated: Bool) {
        warmUp?.cancel()
        warmUp = nil
        super.viewWillDisappear(animated)
        // While the text connection still reaches the field.
        model.willDisappear()
        typing.willDisappear()
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        Self.onScreen.disappeared(keyboardID)
        updateBackdrop()
        model.disappeared()
        dictionaryOffer.disappeared()
        typing.disappeared()
        logLaunch("hidden")
    }

    #if DEBUG && targetEnvironment(simulator)
    override func textWillChange(_ textInput: UITextInput?) {
        super.textWillChange(textInput)
        DraftProbe.shared.callback("textWillChange")
    }

    override func selectionWillChange(_ textInput: UITextInput?) {
        super.selectionWillChange(textInput)
        DraftProbe.shared.callback("selectionWillChange")
    }
    #endif

    override func textDidChange(_ textInput: UITextInput?) {
        super.textDidChange(textInput)
        #if DEBUG && targetEnvironment(simulator)
        DraftProbe.shared.callback("textDidChange")
        #endif
        HostAppResolver.harvest()
        Self.onScreen.moved(keyboardID, to: TypingLogTraits.documentIdentifier(of: textDocumentProxy))
        updateBackdrop()
        model.hostChanged(text: true)
        editor.textChanged()
        dictionaryOffer.hostChanged(textDocumentProxy)
        typing.textDidChange()
    }

    override func selectionDidChange(_ textInput: UITextInput?) {
        super.selectionDidChange(textInput)
        #if DEBUG && targetEnvironment(simulator)
        DraftProbe.shared.callback("selectionDidChange")
        #endif
        HostAppResolver.harvest()
        model.hostChanged()
        editor.textChanged()
        dictionaryOffer.hostChanged(textDocumentProxy)
        typing.textDidChange()
    }

    /// Covers Apple's keyboard when iOS keeps an earlier extension instance
    /// underneath this one in an input-accessory field.
    private func updateBackdrop() {
        let needsBackdrop = Self.onScreen.isOverAnother(keyboardID)
        if needsBackdrop, backdrop == nil, let hostView = hosting?.view {
            let cover = KeyboardBackdropView(frame: view.bounds)
            cover.translatesAutoresizingMaskIntoConstraints = false
            view.insertSubview(cover, belowSubview: hostView)
            NSLayoutConstraint.activate([
                cover.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                cover.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                cover.topAnchor.constraint(equalTo: view.topAnchor),
                cover.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            backdrop = cover
            (inputView as? KeyboardInputView)?.noteHexSubview(cover)
        } else if !needsBackdrop, let cover = backdrop {
            cover.removeFromSuperview()
            backdrop = nil
        }
    }

    /// Opens a URL from inside the extension. `UIApplication.open` is marked
    /// unavailable to extensions at compile time but works at runtime, so it
    /// is reached through the responder chain. `extensionContext.open` is the
    /// documented call but returns false for keyboards on current iOS.
    func openURL(_ url: URL) {
        let selector = NSSelectorFromString("openURL:options:completionHandler:")
        var responder: UIResponder? = self
        while let current = responder {
            if current is UIApplication, current.responds(to: selector), let method = current.method(for: selector) {
                typealias OpenURL = @convention(c) (AnyObject, Selector, NSURL, NSDictionary, AnyObject?) -> Void
                unsafeBitCast(method, to: OpenURL.self)(current, selector, url as NSURL, NSDictionary(), nil)
                return
            }
            responder = current.next
        }
        extensionContext?.open(url, completionHandler: nil)
    }
}
