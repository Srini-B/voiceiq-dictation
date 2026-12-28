import SwiftUI
import UIKit
import VoiceIQBridge

/// The keyboard's side of the bridge. It never records or talks to a model:
/// it sends commands to the app and inserts what comes back.
@MainActor
final class KeyboardModel: ObservableObject {
    @Published private(set) var snapshot = SessionSnapshot()
    @Published private(set) var appAlive = false
    /// A message from the app (a problem, in red) or the keyboard's own hint (in
    /// secondary text), shown for a few seconds.
    @Published private var appNotice: Notice?
    /// A finished dictation that may belong in another field. It is not
    /// typed here unasked; Paste last types it.
    @Published private(set) var waitingResult: Delivery?
    @Published private(set) var waitingForApp = false
    @Published private(set) var hasFullAccess = true
    /// Read once per appearance: UIKit answers wrongly before the host connects.
    @Published private(set) var showsGlobeKey = true
    /// Mirror each offer even if the host doesn't draw marked text or the
    /// field declines it. Never carry transcript text to another document.
    @Published private var previews: [Delivery] = []
    var draftPreview: String? { previews.isEmpty ? nil : previews.map(\.text).joined(separator: " ") }

    /// When the app has not acknowledged a command by then, it is asleep:
    /// open it. The app answers in well under 100 ms when it is running.
    static let acknowledgementTimeout: TimeInterval = 0.7
    static let waiting = Notice(text: "Dictation ready. Paste last puts it here.", isProblem: false)
    struct DraftFeedback: Identifiable {
        let id = UUID()
        let text: String
        let document: UUID?
        let confirmed: Bool
    }
    @Published private(set) var draftFeedback: DraftFeedback?
    private var queuedFeedback: [DraftFeedback] = []
    /// A repair began taking a stray draft out and could not finish.
    static let partLeftNotice = "Part of what you said may still be in the field"

    weak var controller: KeyboardViewController?
    /// Makes the keyboard's edits, so the edit panel can undo a dictation.
    weak var editor: EditController?
    /// Called after a dictation delivery is typed so Hex's suggestion strip can offer Undo dictation.
    var onDidInsertDictation: ((String, String, String) -> Void)?
    /// Called after this keyboard marked a draft or changed it. The host
    /// tells a keyboard only of changes made elsewhere, so without this the
    /// keys keep the Shift they had before the draft went in.
    var onDraftChange: (() -> Void)?
    /// The user tapped the mic: start, stop or cancel a dictation.
    var onMicTapped: (() -> Void)?
    /// Called just before a dictation delivery or its draft is typed, while the field is
    /// as it was, so the dictation before it settles on that text
    /// (`DictationLearning.willInsert`).
    var onWillInsertDictation: (() -> Void)?
    /// Called on every poll while on screen, so a dictation's edit window ends on time
    /// (`DictationLearning.tick`).
    var onPoll: (() -> Void)?
    private let store = SharedStore.shared
    private var observer: UUID?
    private var timer: Timer?
    private var pendingCommandID: UUID?
    private var pendingSince: Date?
    private var shownNoticeID: UUID?
    /// The waiting result this keyboard has logged, so the log has one line
    /// for it, not one per poll.
    private var loggedWaitingID: UUID?
    /// The result this keyboard held back while it was in no field, logged once.
    private var loggedHeldID: UUID?
    /// The draft this keyboard typed, one part per dictation, until their
    /// written text comes or it stays as heard.
    private var draft: KeyboardDraft?
    /// The drafts this keyboard typed, newest last. `SharedStore.typedDraftID`
    /// names only the last one; the written text of an earlier part of a
    /// joined draft that ended early must not be typed beside its transcript
    /// either. In the keyboard's own `UserDefaults`, since a written text can
    /// reach a later keyboard process.
    private static var typedDraftIDs: [UUID] {
        get { (UserDefaults.standard.stringArray(forKey: typedDraftIDsKey) ?? []).compactMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue.suffix(8).map(\.uuidString), forKey: typedDraftIDsKey) }
    }
    private static let typedDraftIDsKey = "keyboard.typedDraftIDs"
    /// A draft this keyboard could not type, logged once.
    private var skippedDraftID: UUID?
    /// The check of the write that ended a draft (`DraftCheck`), while it
    /// runs. Nothing else is written to the field meanwhile: keys wait
    /// (`EditController.holdsEdits`), and so do results and new drafts.
    private var checker: DraftChecker<DraftCheck>?
    /// Before a new draft: whether the keyboard's copy of the field is the
    /// field (`DraftCopyCheck`). Keys, results and drafts wait for it too.
    private var copyChecker: DraftChecker<DraftCopyCheck>?
    /// The offered draft whose field copy was confirmed, to type next.
    private var confirmedDraftID: UUID?
    var checksDraft: Bool { checker != nil || copyChecker != nil }
    /// Input sessions where a draft was refused or left a stray copy: no
    /// more drafts there. In memory only; `documentIdentifier` names one
    /// focus of one field.
    private var failedSessions: Set<UUID> = []
    /// The place the held draft was typed in (`DraftPlaces.key`), nil when
    /// the app could not be named.
    private var draftPlace: String?
    /// How long a typed draft waits for its written text.
    private static let draftLimit: TimeInterval = 60
    /// The input session this keyboard is in. Nil until the first poll
    /// after it appears, and once it has been in no field for `moveGap`.
    private var session: InputSession?

    private struct InputSession {
        let documentID: UUID
        let entered = Date()
        var host: String?
        /// How often the app could not be named. The resolver logs each
        /// miss, so polling asks it `hostRetryLimit` times and then stops.
        var hostMisses: Int
        /// Focus came here from another field while the keyboard stayed up.
        /// The field a result left is never reached that way, so the
        /// empty-field guess is not made here.
        let movedHere: Bool
    }

    /// Since when this keyboard has been in no field. Focus that moves from
    /// one field to another can read as no field for one poll (measured in
    /// the iOS 27.2 Simulator); a dismissal lasts longer than `moveGap`.
    private var noFieldSince: Date?
    private static let moveGap: TimeInterval = 1
    private var hostRetriedAt = Date.distantPast
    private static let hostRetryLimit = 3
    /// Fields for an address, a code or a number, besides `TypingBridge.noAssistance`.
    private static let notProse: Set<UITextContentType> = [.username, .emailAddress, .URL]
    /// The last poll's reading of the field. A result is typed on what the
    /// field looks like only when two polls agree, so a reading taken while
    /// the host is still connecting cannot place it.
    private var lastReading: FieldIdentity?

    /// The session phase, trusting the snapshot only while the app is alive.
    /// A dictation the app was recording or writing when it stopped answering
    /// stays `.processing`: iOS suspended the app or ended it, and opening
    /// the app finishes or recovers it.
    var phase: SessionSnapshot.Phase {
        if appAlive { return snapshot.phase }
        return needsAppToFinish ? .processing : .off
    }

    var needsAppToFinish: Bool {
        !appAlive && (snapshot.phase == .processing || snapshot.phase == .recording)
    }

    private var pasteResult: Delivery? { waitingResult ?? snapshot.newerResult ?? snapshot.delivery }
    var lastText: String? { pasteResult?.text }

    /// The keyboard's one-line message. A waiting result is not mentioned
    /// while the next dictation is under way.
    var notice: Notice? {
        appNotice ?? (waitingResult == nil || phase.hasDictation ? nil : Self.waiting)
    }

    // MARK: - Lifecycle

    /// The keyboard on screen. iOS can keep an earlier instance alive in the
    /// same process, still polling, with a text connection that no longer
    /// reaches any field; only this one may type.
    private static weak var onScreen: KeyboardModel?
    private let instanceTag = String(UUID().uuidString.prefix(4))
    /// This keyboard first showed while a dictation ran (after a trip to the
    /// app, or rebuilt by iOS). Its writes while it goes may be dropped: a
    /// draft it held then vanished from Messages and Reminders on a switch
    /// to another keyboard, whether kept by `unmarkText` or by an insert of
    /// its own text (iOS 27 Simulator, 2026-12-07, #229).
    private var shownMidDictation = false

    func appeared() {
        Self.onScreen = self
        session = nil
        noFieldSince = nil
        hasFullAccess = controller?.hasFullAccess ?? false
        if hasFullAccess { store.noteKeyboardSeen() }
        observer = DarwinNotifier.observe(.state) { [weak self] in
            Task { @MainActor in self?.refresh() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
        // Each appearance: iOS may show this instance again later, idle.
        shownMidDictation = appAlive && snapshot.phase.hasDictation
        if shownMidDictation {
            KeyboardLog.note("[\(instanceTag)] keyboard shown while \(snapshot.phase.rawValue) (session \(Self.tag(documentID)))")
        }
    }

    func refreshHostTraits() {
        let needsGlobe = controller?.needsInputModeSwitchKey ?? true
        if needsGlobe != showsGlobeKey { showsGlobeKey = needsGlobe }
    }

    /// A switch to another keyboard is starting (the globe's touch, the
    /// strip's next keyboard): a draft still marked becomes plain text now,
    /// while this keyboard still reaches its field. From `willDisappear` an
    /// `unmarkText` may not reach it, and the next keyboard then drops the
    /// marked text: in the iOS 27 Simulator, every switch from a keyboard
    /// made during the recording left Messages and Reminders empty (#229).
    /// `immediate`: the switch follows in the same turn (the touch's end,
    /// the strip's next keyboard), so from a keyboard shown mid-dictation the
    /// field may drop the keep as it does on dismissal.
    func willSwitchKeyboard(immediate: Bool = false) {
        keepDraft(.alone, because: "you switched keyboards", checks: false, sure: !(immediate && shownMidDictation))
    }

    /// The keyboard is going: a draft still marked becomes plain text, as
    /// heard. Its written text is in Paste last and History.
    /// From a keyboard shown mid-dictation the field may not keep it, so
    /// History doesn't say the transcript is there (`shownMidDictation`).
    func willDisappear() {
        checker?.abandon("the keyboard was dismissed", putsBack: true)
        copyChecker?.abandon("the keyboard was dismissed", putsBack: true)
        keepDraft(.alone, because: "the keyboard was dismissed", checks: false, sure: !shownMidDictation)
    }

    /// The app and input session this keyboard last typed a draft in. When
    /// another app is opened over a draft, iOS tells the keyboard seconds
    /// later, and what it writes until then and on being told reaches no
    /// field: back in Messages the draft was still marked, with no keyboard
    /// holding it, and the next key would have replaced it (iOS 27 Simulator;
    /// `activities/2026-11-28-iphone-draft-swap-by-insert.md`). A keyboard
    /// cannot tell which of its writes were lost, so the next input session
    /// in that app begins with `unmarkText` (`settleLeftDraft`). Kept on
    /// disk: iOS often ends the keyboard's process while its app is away.
    private static var lastDraftPlace: (host: String, session: UUID)? {
        get {
            guard let pair = UserDefaults.standard.stringArray(forKey: lastDraftPlaceKey), pair.count == 2,
                  let session = UUID(uuidString: pair[1]) else { return nil }
            return (pair[0], session)
        }
        set { UserDefaults.standard.set(newValue.map { [$0.host, $0.session.uuidString] }, forKey: lastDraftPlaceKey) }
    }
    private static let lastDraftPlaceKey = "keyboard.lastDraftPlace"

    /// Makes plain a draft left marked in an earlier input session
    /// (`lastDraftPlace`); in a field with no marked text `unmarkText`
    /// changes nothing. In that draft's app it is sent once and the place
    /// forgotten. An app that cannot be named, which is every app in a new
    /// keyboard process, may be that app: waiting for a name would leave the
    /// draft to the next key, so each such session gets one too, and the
    /// place is kept until that app is named. True when it was sent, which
    /// must be this turn's only write.
    private func settleLeftDraft() -> Bool {
        guard draft == nil, let left = Self.lastDraftPlace, let session, session.documentID == documentID,
              session.documentID != left.session, session.documentID != settledSession,
              let proxy = controller?.textDocumentProxy else { return false }
        settledSession = session.documentID
        resolveHostIfMissing(now: true)
        let host = self.session?.host
        guard host == nil || left.host.isEmpty || host == left.host else { return false }
        if host != nil { Self.lastDraftPlace = nil }
        proxy.unmarkText()
        lastUnmark = Date()
        noteMarkedTextCall()
        KeyboardLog.note("[\(instanceTag)] new session in \(host ?? "an unresolved host"): unmarkText sent, in case the draft typed in \(left.host) is still marked")
        return true
    }
    /// The input session `settleLeftDraft` has looked at, once each.
    private var settledSession: UUID?
    /// When this keyboard last called `unmarkText`. Polls can share a turn
    /// of the run loop (the timer's and a ping's), and an insert or new
    /// marked text in that turn would reach the host first.
    private var lastUnmark = Date.distantPast
    private static let unmarkQuiet: TimeInterval = 0.05

    /// True from a call of `setMarkedText` or `unmarkText` until the main
    /// queue runs again, which is the next run loop turn. The keys wait for
    /// it (`EditController.runsNow`): the host would apply a key of this turn
    /// before the marked-text call.
    private(set) var markedTextThisTurn = false

    private func noteMarkedTextCall() {
        guard !markedTextThisTurn else { return }
        markedTextThisTurn = true
        DispatchQueue.main.async { [weak self] in self?.markedTextThisTurn = false }
    }

    /// The user is about to edit the field with this keyboard, in this same
    /// turn. The draft is made plain text first (`KeyboardDraft.Commit`), so
    /// the edit goes in after it instead of replacing it, and stays as heard.
    func userWillEdit() {
        keepDraft(.beforeEdit, because: "you typed in the field")
    }

    /// The host says its text or selection changed: a draft the change
    /// touched stays as heard now, not at the next poll.
    /// `text`: from `textDidChange`, whose context is what the host pushed.
    func hostChanged(text: Bool = false) {
        // In another field a check can't read its own, and would end only on
        // its timer: keys typed here meanwhile would wait for it and be
        // dropped as typed for the field it left.
        if let documentID {
            if let checker, checker.documentID != documentID {
                checker.abandon("the keyboard moved to another field")
            }
            if let copyChecker, copyChecker.documentID != documentID {
                copyChecker.abandon("the keyboard moved to another field")
            }
        }
        if let checker {
            if text { checker.hostTextChanged() }
            return
        }
        if let copyChecker {
            if text { copyChecker.hostTextChanged() }
            return
        }
        keepDraftIfDisturbed()
    }

    /// The text before the cursor with the held draft in it
    /// (`KeyboardDraft.textBefore`). Nil while this keyboard holds no draft
    /// in this field: the proxy's text is then the field's.
    var textBeforeWithDraft: String? {
        guard let held = draft, documentID == held.documentID, let proxy = controller?.textDocumentProxy else { return nil }
        return held.textBefore(proxy)
    }

    /// Ends the draft this keyboard holds, leaving its text in the field as
    /// heard. Its written text is in Paste last and History. `moved`: the
    /// keyboard is in another field, so the draft's field can't be read.
    /// `checks`: the field is still here, so the write that kept it is
    /// checked (`DraftCheck`). `sure`: false when the field may drop the
    /// write, so History isn't told the transcript stayed.
    private func keepDraft(_ commit: KeyboardDraft.Commit, because reason: String, moved: Bool = false,
                           checks: Bool = true, sure: Bool = true) {
        guard let held = draft else { return }
        draft = nil
        lastUnmark = Date()
        // Read before `keep` makes it plain: the field as the draft left it.
        // A field this keyboard can't read is another input session, or none.
        var inField = false, read = false
        if documentID == held.documentID, let proxy = controller?.textDocumentProxy {
            read = true
            inField = held.isInPlace(proxy) && sure
            let unmarked = held.keep(proxy, commit)
            if unmarked { noteMarkedTextCall() }
            if inField, checks, !moved {
                KeyboardLog.note("[\(instanceTag)] draft stays as heard: \(reason)")
                // Said once the check knows the transcript is what stayed:
                // a field that refused it holds nothing of it.
                startCheck(held, typed: held.text, ending: unmarked ? .unmark : .insert, written: nil,
                           kept: reason)
                return
            }
        }
        KeyboardLog.note("[\(instanceTag)] draft stays as heard: \(reason) (field \(read ? "read" : "not read"), in field: \(inField))")
        reportKept(held, because: reason, inField: inField)
    }

    /// Tells the app which dictations' drafts stayed as heard, for History,
    /// and says so here. Parts whose written text is already in the marked
    /// text went in written. `inField` is false when the field was cleared
    /// or changed around the draft, or the keyboard left it.
    private func reportKept(_ held: KeyboardDraft, because reason: String, inField: Bool) {
        store.reportKeptDrafts(held.parts.filter { $0.written == nil || $0.pendingInsert }.map(\.id),
                               reason: reason, inField: inField)
        showKept(reason, inField: inField)
    }

    private func showKept(_ reason: String, inField: Bool) {
        let title = inField ? "Kept as heard" : "Couldn't see the text land"
        let message = "\(title): \(reason). Check History."
        showDraftFeedback(message, document: nil)
        if !phase.isDictating { UIAccessibility.post(notification: .announcement, argument: message) }
        #if DEBUG && targetEnvironment(simulator)
        DraftProbe.shared.record(["event": "notice", "text": message])
        #endif
    }

    private func showDraftFeedback(_ text: String, document: UUID?, confirmed: Bool = false) {
        queuedFeedback.append(DraftFeedback(text: text, document: document, confirmed: confirmed))
        showNextFeedback()
    }

    private func showNextFeedback() {
        guard draftFeedback == nil, !queuedFeedback.isEmpty else { return }
        let feedback = queuedFeedback.removeFirst()
        draftFeedback = feedback
        DispatchQueue.main.asyncAfter(deadline: .now() + (feedback.document == nil ? 4 : 1.2)) { [weak self] in
            guard let self, self.draftFeedback?.id == feedback.id else { return }
            self.draftFeedback = nil
            self.showNextFeedback()
        }
    }

    private func keepDraftIfDisturbed() {
        guard let held = draft, documentID == held.documentID, let proxy = controller?.textDocumentProxy,
              !held.isInPlace(proxy) else { return }
        keepDraft(.alone, because: "the field was cleared or changed around it")
    }

    func disappeared() {
        checker?.abandon("the keyboard was dismissed")
        copyChecker?.abandon("the keyboard was dismissed")
        draftFeedback = nil
        queuedFeedback = []
        previews = []
        if Self.onScreen === self { Self.onScreen = nil }
        if let observer { DarwinNotifier.removeObserver(observer) }
        observer = nil
        timer?.invalidate()
        timer = nil
    }

    /// Darwin pings are dropped while a process is suspended, so the keyboard
    /// also polls while it is on screen. Reads are local and cheap.
    private func refresh() {
        trackSession()
        queuedFeedback.removeAll { $0.document != nil && $0.document != documentID }
        if let document = draftFeedback?.document, document != documentID {
            draftFeedback = nil
            showNextFeedback()
        }
        onPoll?()
        // The host applies a turn's insertions before its `unmarkText`, and
        // new marked text replaces marked text. So the turn that ends a
        // draft with `unmarkText` types no result, and a new draft is marked
        // only in a turn that began with none. The same goes for the turn
        // that makes a left draft plain, and for `unmarkQuiet` after either.
        let heldDraft = checksDraft || draft != nil || settleLeftDraft() || Date().timeIntervalSince(lastUnmark) < Self.unmarkQuiet
        keepDraftIfDisturbed()
        let held = draft
        let fresh = store.snapshot
        if fresh != snapshot { snapshot = fresh }
        let alive = store.appIsAlive()
        if alive != appAlive { appAlive = alive }
        if alive, fresh.phase == .recording, fresh.field == nil, let start = fresh.recordingStartedAt,
           let session, session.documentID == documentID, fieldTakesProse {
            store.noteActionField(host: session.host, session: session.documentID, entered: session.entered, recordingStartedAt: start)
        }
        var visible = previews.filter { preview in
            guard let documentID, documentID == preview.destination?.documentID else { return false }
            if checksDraft { return true }
            if held?.parts.contains(where: { $0.id == preview.id && $0.pendingInsert }) == true { return true }
            if fresh.delivery?.replacesDraft == preview.id {
                return fresh.delivery?.isPending(handledID: store.insertedDeliveryID) == true && waitingResult == nil
            }
            return alive && (fresh.draft?.id == preview.id || fresh.writingDrafts?.contains(preview.id) == true)
        }
        if let offered = fresh.draft, offered.isFreshDraft(), alive, let documentID,
           offered.destination?.documentID == documentID, fresh.delivery?.replacesDraft != offered.id,
           !visible.contains(where: { $0.id == offered.id }) {
            visible.append(offered)
        }
        if visible != previews { previews = visible }
        if let pendingCommandID, store.handledCommandID == pendingCommandID {
            self.pendingCommandID = nil
            waitingForApp = false
        }
        if waitingForApp, let pendingSince, Date().timeIntervalSince(pendingSince) > 12 {
            waitingForApp = false
            pendingCommandID = nil
        }
        if !checksDraft, draft != nil || !heldDraft { deliverIfNeeded() }
        dropDraftIfOver()
        // A later dictation's draft joins one still held, unless this turn
        // already changed it.
        if !checksDraft, !heldDraft || (draft != nil && draft === held && !markedTextThisTurn) { typeDraftIfNeeded() }
        showNoticeIfNeeded()
    }

    // MARK: - Actions

    func micTapped() {
        onMicTapped?()
        guard hasFullAccess else {
            controller?.openURL(BridgeURL.setup)
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        switch phase {
        case .starting, .recording:
            // The text goes where Stop was tapped.
            let field = fieldForCommand()
            KeyboardLog.note("[\(instanceTag)] stop in \(Self.describe(field))")
            send(KeyboardCommand(action: .stop, field: field, surroundingText: textForWriter()))
        case .processing:
            if needsAppToFinish { controller?.openURL(BridgeURL.app) }
            else if !waitingForApp { start() }
        case .warm, .off:
            start()
        }
    }

    func cancelTapped() {
        guard phase == .recording else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        send(KeyboardCommand(action: .cancel))
    }

    struct Notice: Equatable {
        let id = UUID()
        let text: String
        let isProblem: Bool
    }

    /// Types the last result here, wherever it belonged.
    func pasteLast() {
        // After the marked-text call of this turn, as every edit (`EditController.runsNow`).
        guard !markedTextThisTurn else {
            DispatchQueue.main.async { [weak self] in self?.pasteLast() }
            return
        }
        guard !checksDraft, draft == nil else { return flash("Still finishing this dictation", for: 2, isProblem: false) }
        guard let delivery = pasteResult else {
            // Without Full Access the app's last dictation can't be read, not that there is none.
            return flash(hasFullAccess ? "Nothing dictated yet" : "Allow Full Access to paste dictations", for: 3, isProblem: false)
        }
        // Without the line break the writing model asked for where it was dictated.
        guard insert(LineStart.dropped(from: delivery.text)) != nil,
              delivery.id == store.snapshot.delivery?.id, delivery.id != store.insertedDeliveryID else { return }
        store.markInserted(delivery)
        waitingResult = nil
        KeyboardLog.note("[\(instanceTag)] result typed with Paste last in \(Self.describe(currentField()))")
    }

    private func flash(_ text: String, for seconds: Double, isProblem: Bool) {
        let shown = Notice(text: text, isProblem: isProblem)
        appNotice = shown
        UIAccessibility.post(notification: .announcement, argument: text)
        #if DEBUG && targetEnvironment(simulator)
        DraftProbe.shared.record(["event": "notice", "text": text])
        #endif
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            if self?.appNotice == shown { self?.appNotice = nil }
        }
    }

    private func start() {
        let field = fieldForCommand()
        KeyboardLog.note("[\(instanceTag)] start in \(Self.describe(field))")
        let command = KeyboardCommand(action: .start, field: field, surroundingText: textForWriter())
        let alive = appAlive
        send(command)
        waitingForApp = true
        pendingCommandID = command.id
        pendingSince = Date()
        guard alive else {
            openApp(for: command)
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.acknowledgementTimeout) { [weak self] in
            guard let self, self.pendingCommandID == command.id,
                  self.store.handledCommandID != command.id else { return }
            self.openApp(for: command)
        }
    }

    private func send(_ command: KeyboardCommand) {
        store.append(command)
    }

    private func openApp(for command: KeyboardCommand) {
        controller?.openURL(BridgeURL.start(commandID: command.id, host: command.hostBundleID))
    }

    // MARK: - Where the keyboard is

    /// The input session, new each time a field takes focus
    /// (`FieldIdentity.documentID`). Nil once the keyboard is dismissed, while
    /// this model can still be polling with its view in a window.
    private var documentID: UUID? {
        controller.flatMap { TypingLogTraits.documentIdentifier(of: $0.textDocumentProxy) }
    }

    /// Notes each new input session, so a result can tell whether the keyboard
    /// has been in another field of its app since (`Delivery.isFirstReturn`).
    private func trackSession() {
        guard Self.onScreen === self, controller?.viewIfLoaded?.window != nil else {
            session = nil
            return
        }
        guard let documentID else {
            let since = noFieldSince ?? Date()
            noFieldSince = since
            if Date().timeIntervalSince(since) > Self.moveGap { session = nil }
            return
        }
        noFieldSince = nil
        guard session?.documentID != documentID else { return }
        let host = controller.flatMap(HostAppResolver.currentHost(for:))
        session = InputSession(documentID: documentID, host: host, hostMisses: host == nil ? 1 : 0,
                               movedHere: session != nil)
        lastReading = nil
        store.noteFieldVisit(host: session?.host, session: documentID)
    }

    /// The app, the session and the text around the cursor: everything a
    /// keyboard can say about the field it is in. The app is the one named
    /// for this session; a tap can come before a poll has seen the session.
    private func currentField() -> FieldIdentity {
        let proxy = controller?.textDocumentProxy
        let documentID = documentID
        return FieldIdentity(hostBundleID: session?.documentID == documentID ? session?.host : nil,
                             documentID: documentID,
                             draft: Draft.fingerprint(before: proxy?.documentContextBeforeInput,
                                                      after: proxy?.documentContextAfterInput))
    }

    /// The field a tap on Dictate or Stop is for. The tap can come before
    /// the next poll has seen a new session.
    private func fieldForCommand() -> FieldIdentity {
        trackSession()
        resolveHostIfMissing(now: true)
        return currentField()
    }

    /// Whether the field takes ordinary text. A result is typed into an
    /// address, code or number field only when Stop was tapped there.
    private var fieldTakesProse: Bool {
        guard let proxy = controller?.textDocumentProxy else { return false }
        if let type = proxy.textContentType ?? nil,
           TypingBridge.noAssistance.contains(type) || Self.notProse.contains(type) { return false }
        return (proxy.keyboardType ?? .default) == .default
    }

    /// The arbiter often names the app only a moment after the keyboard
    /// appears. Asked again when a decision needs it: once a second and
    /// `hostRetryLimit` times at most while polling, and at once for a tap
    /// (`now`).
    private func resolveHostIfMissing(now: Bool = false) {
        guard let current = session, current.host == nil, current.documentID == documentID else { return }
        guard now || (current.hostMisses < Self.hostRetryLimit && Date().timeIntervalSince(hostRetriedAt) > 1) else { return }
        hostRetriedAt = Date()
        guard let host = controller.flatMap(HostAppResolver.currentHost(for:)) else {
            session?.hostMisses += 1
            return
        }
        session?.host = host
        store.noteFieldVisit(host: host, session: current.documentID)
    }

    private static func describe(_ field: FieldIdentity) -> String {
        "\(field.hostBundleID ?? "an unresolved host"), session \(tag(field.documentID)), \(field.draft == nil ? "empty" : "with text")"
    }

    /// Enough of a session's ID to tell two apart in the log.
    private static func tag(_ documentID: UUID?) -> String {
        documentID.map { String($0.uuidString.prefix(4)) } ?? "unknown"
    }

    // MARK: - Results

    /// Types a finished dictation into its field, once (`Delivery.route`).
    ///
    /// A result belongs in the field where Stop was tapped, or where Dictate
    /// was when it was stopped from outside a keyboard, and waits for a
    /// keyboard there. iOS does not let a keyboard recognise a field it has
    /// left, so on return the field is judged by its app and the text around
    /// the cursor; anywhere that does not fit, the result is only offered.
    /// Only the keyboard on screen may act (iOS can keep an earlier instance
    /// alive, still polling, with a text connection that reaches no field),
    /// and a result is marked handled only by the keyboard that types it.
    private func deliverIfNeeded() {
        // A result typed now would reach the host before this turn's
        // marked-text call; the next poll types it.
        guard Self.onScreen === self, controller?.viewIfLoaded?.window != nil, !markedTextThisTurn else { return }
        guard let delivery = snapshot.delivery, delivery.isPending(handledID: store.insertedDeliveryID) else {
            if waitingResult != nil { waitingResult = nil }
            return
        }
        if let named = delivery.replacesDraft,
           draft?.holds(named) == true || named == store.typedDraftID || Self.typedDraftIDs.contains(named) {
            return finishDraft(with: delivery)
        }
        // A dismissed keyboard can keep polling with its view in a window.
        // It is in no field, so it must not type the result or mark it handled.
        guard documentID != nil else {
            if loggedHeldID != delivery.id {
                loggedHeldID = delivery.id
                KeyboardLog.note("[\(instanceTag)] result held: this keyboard is in no field")
            }
            return
        }
        if delivery.destination?.hostBundleID != nil { resolveHostIfMissing() }
        let here = currentField()
        let settled = here == lastReading
        lastReading = here
        let route = delivery.route(in: here, handledID: store.insertedDeliveryID,
                                   firstReturn: session?.movedHere == false
                                       && delivery.isFirstReturn(to: here, visits: store.fieldVisits),
                                   takesProse: fieldTakesProse)
        switch route {
        case .type(let match):
            guard match == .sameSession || settled else { return }
            // This is a plain delivery, not the final for any draft still
            // here. It must never commit or replace somebody else's words.
            guard draft == nil, let documentID, let proxy = controller?.textDocumentProxy else { return }
            guard (proxy.selectedText ?? "").isEmpty, waitingResult?.id != delivery.id else {
                if waitingResult != delivery { waitingResult = delivery }
                return
            }
            onWillInsertDictation?()
            if waitingResult != nil { waitingResult = nil }
            let before = proxy.documentContextBeforeInput ?? "", after = proxy.documentContextAfterInput ?? ""
            let readable = !before.isEmpty || !after.isEmpty || !proxy.hasText
            let fitted = surroundingText()?.fitted(delivery.text) ?? LineStart.dropped(from: delivery.text)
            guard !fitted.isEmpty, self.documentID == documentID, (proxy.selectedText ?? "").isEmpty else { return }
            store.markInserted(delivery)
            proxy.insertText(fitted)
            let preview = fitted.trimmingCharacters(in: .whitespacesAndNewlines)
            // Hidden context can't establish a starting point for a cursor
            // probe. Preview the result without claiming a delivery receipt.
            guard readable else {
                showDraftFeedback(preview, document: documentID)
                return
            }
            let check = DraftCheck(before: before, after: after, typed: fitted, draft: "", ending: .plain, timing: DraftCheck.timing)
            verify(check, in: documentID) { [weak self] outcome, left in
                guard let self else { return }
                if outcome == .clean, !left {
                    self.confirm(fitted, before: before, after: after, previews: [preview], document: documentID)
                } else {
                    self.deliveryFailed(outcome, ids: [delivery.replacesDraft].compactMap { $0 }, isFinal: true)
                }
            }
            KeyboardLog.note("[\(instanceTag)] result typed in \(Self.describe(here)): \(match.rawValue)")
        case .offer:
            guard settled else { return }
            if waitingResult != delivery { waitingResult = delivery }
            guard loggedWaitingID != delivery.id else { return }
            loggedWaitingID = delivery.id
            let destination = delivery.destination.map(Self.describe) ?? "no field"
            KeyboardLog.note("[\(instanceTag)] result waits for \(destination); offered in \(Self.describe(here))")
        case .leave:
            if waitingResult != nil { waitingResult = nil }
        }
    }

    // MARK: - Drafts

    /// Types the transcript as an underlined draft while the writing model
    /// rewrites it (`SessionSnapshot.draft`), only in the input session Stop
    /// was tapped in, in a prose field, and says so
    /// (`SharedStore.typedDraftID`). A draft still held from an earlier
    /// dictation takes it as its next part (`KeyboardDraft.add`). The written
    /// text then replaces it (`finishDraft`). Where it types none (not a
    /// prose field, a selection, a line break, an input session or a kind of
    /// field where drafts failed) it says so at once
    /// (`SharedStore.declinedDraftID`), and the written text comes alone.
    private func typeDraftIfNeeded() {
        guard let offered = snapshot.draft, offered.id != store.typedDraftID,
              offered.id != skippedDraftID, offered.isFreshDraft(), appAlive, snapshot.phase.hasDictation,
              Self.onScreen === self, controller?.viewIfLoaded?.window != nil,
              let proxy = controller?.textDocumentProxy, let documentID,
              offered.route(in: currentField(), handledID: nil, firstReturn: false) == .type(.sameSession)
        else { return }
        resolveHostIfMissing(now: true)
        let host = session?.host
        let place = draft == nil ? host.map { DraftPlaces.key(host: $0, traits: FieldTraits.signature(of: proxy)) } : draftPlace
        let skip: String? = if !fieldTakesProse { "not a prose field" }
            else if failedSessions.contains(documentID) { "a draft failed in this field" }
            else if let place, store.draftPlaces.skipsDrafts(place) { "drafts failed in this kind of field lately" }
            // What `KeyboardDraft.type` declines, decided before the copy
            // check moves the cursor (which would collapse a selection).
            else if draft == nil, !(proxy.selectedText ?? "").isEmpty { "text is selected" }
            else if draft == nil, (proxy.documentContextBeforeInput ?? "").isEmpty,
                    (proxy.documentContextAfterInput ?? "").isEmpty, proxy.hasText { "the field shows no text around the cursor" }
            else if !KeyboardDraft.canType(offered.text) { "the transcript has a line break" }
            else { nil }
        // A new draft goes in only on a copy of the field the host confirmed.
        if skip == nil, draft == nil, confirmedDraftID != offered.id {
            return confirmCopy(for: offered, documentID: documentID, proxy: proxy)
        }
        confirmedDraftID = nil
        // Before the draft goes in, as for a delivery typed in.
        if skip == nil { onWillInsertDictation?() }
        guard skip == nil, let typed = typeOrAdd(offered, documentID: documentID, into: proxy) else {
            skippedDraftID = offered.id
            store.declinedDraftID = offered.id
            #if DEBUG && targetEnvironment(simulator)
            DraftProbe.shared.record(["event": "declined", "reason": skip ?? "type",
                                      "afterOfferMs": Int(Date().timeIntervalSince(offered.createdAt) * 1000)])
            #endif
            KeyboardLog.note("[\(instanceTag)] draft declined: \(skip ?? "text is selected, the transcript has a line break, or the field changed"); the written text comes alone")
            return
        }
        let joined = draft != nil
        draft = typed
        draftPlace = place
        noteMarkedTextCall()
        Self.lastDraftPlace = (host ?? "", documentID)
        // Undo replays edits before the cursor, which the draft has moved.
        editor?.resetUndo()
        // Only once it is in: the app then sends the written text to replace it.
        store.typedDraftID = offered.id
        Self.typedDraftIDs.append(offered.id)
        onDraftChange?()
        KeyboardLog.note("[\(instanceTag)] draft typed in \(Self.describe(currentField()))\(joined ? ", after the earlier one still being written" : "")")
    }

    /// Confirms the keyboard's copy of the field (`DraftCopyCheck`), then
    /// types the draft; where it can't be confirmed the draft is declined,
    /// and the place learns nothing (the field may simply have been slow).
    private func confirmCopy(for offered: Delivery, documentID: UUID, proxy: UITextDocumentProxy) {
        guard let controller else { return }
        let copy = DraftCheck.Reading(before: proxy.documentContextBeforeInput ?? "",
                                      after: proxy.documentContextAfterInput ?? "")
        let started = Date()
        let checker = DraftChecker(DraftCopyCheck(copy: copy), in: controller, documentID: documentID) { [weak self] outcome in
            guard let self else { return }
            let left = self.copyChecker?.abandoned == true || self.documentID != documentID
            let trace = self.copyChecker?.trace.joined(separator: ", ") ?? ""
            self.copyChecker = nil
            let took = Int(Date().timeIntervalSince(started) * 1000)
            KeyboardLog.note("[\(self.instanceTag)] field copy: \(outcome) in \(took) ms (\(trace))")
            #if DEBUG && targetEnvironment(simulator)
            DraftProbe.shared.record(["event": "copyCheck", "outcome": "\(outcome)", "tookMs": took, "trace": trace])
            if case .unconfirmed(let reason) = outcome {
                DraftProbe.shared.record(["event": "declined", "reason": reason,
                                          "afterOfferMs": Int(Date().timeIntervalSince(offered.createdAt) * 1000)])
            }
            #endif
            switch outcome {
            case .confirmed:
                self.confirmedDraftID = offered.id
            case .unconfirmed(let reason):
                self.skippedDraftID = offered.id
                self.store.declinedDraftID = offered.id
                KeyboardLog.note("[\(self.instanceTag)] draft declined: \(reason); the written text comes alone")
            }
            if left { self.editor?.dropHeld() } else { self.editor?.releaseHeld() }
            // In a later turn than the cursor's last move.
            DispatchQueue.main.async { [weak self] in self?.typeDraftIfNeeded() }
        }
        copyChecker = checker
        checker.start()
    }

    /// A new draft, or the held one with `offered` added. Never a second
    /// draft beside a held one, whose marked text it would replace.
    private func typeOrAdd(_ offered: Delivery, documentID: UUID, into proxy: UITextDocumentProxy) -> KeyboardDraft? {
        guard let held = draft else {
            return KeyboardDraft.type(offered.text, id: offered.id, documentID: documentID, into: proxy,
                                      fit: fit())
        }
        return held.documentID == documentID
            && held.add(offered.text, id: offered.id, to: proxy, fit: fit()) ? held : nil
    }

    /// The written text for a part of the draft (`Delivery.replacesDraft`).
    /// It replaces that part only in the input session this keyboard typed
    /// it in, and only while the field looks as the draft left it
    /// (`KeyboardDraft.replace`). Otherwise the draft stays as heard and the
    /// written text is in Paste last and History.
    private func finishDraft(with delivery: Delivery) {
        if waitingResult != nil { waitingResult = nil }
        guard let held = draft, let id = delivery.replacesDraft, held.holds(id) else {
            store.markInserted(delivery)
            KeyboardLog.note("[\(instanceTag)] written text not typed: its draft went in where this keyboard no longer is, and stays as heard")
            // The keyboard that ended the draft already gave its reason.
            // Don't announce a second refusal, or replace the original cause.
            if let id = delivery.replacesDraft, !store.keptDrafts.contains(where: { $0.draftID == id }) {
                store.reportKeptDrafts([id], reason: "the keyboard left its field", inField: false)
                showKept("the keyboard left its field", inField: false)
            }
            if let documentID, documentID == delivery.destination?.documentID {
                showDraftFeedback(delivery.text.trimmingCharacters(in: .whitespacesAndNewlines), document: documentID)
            }
            return
        }
        // Focus moving between fields reads as no field for one poll.
        guard let documentID else { return }
        store.markInserted(delivery)
        guard documentID == held.documentID, let proxy = controller?.textDocumentProxy else {
            draft = nil
            KeyboardLog.note("[\(instanceTag)] written text not typed: the keyboard moved to another field; the draft stays as heard")
            reportKept(held, because: "the keyboard moved to another field", inField: false)
            return
        }
        // Before the swap, which makes a kept draft plain.
        let inPlace = held.isInPlace(proxy)
        switch held.replace(id, with: delivery.text, in: proxy, fit: fit()) {
        case .replaced(let fitted):
            draft = nil
            KeyboardLog.note("[\(instanceTag)] written text replaced its draft in \(Self.describe(currentField()))")
            startCheck(held, typed: fitted, ending: .insert, written: fitted)
        case .waiting:
            for preview in held.replacementPreviews { showDraftFeedback(preview, document: held.documentID) }
            noteMarkedTextCall()
            onDraftChange?()
            KeyboardLog.note("[\(instanceTag)] written text in its draft, which waits for an earlier dictation's written text")
        case .kept:
            draft = nil
            lastUnmark = Date()
            noteMarkedTextCall()
            KeyboardLog.note("[\(instanceTag)] written text not typed: the field changed around its draft, which stays as heard")
            reportKept(held, because: inPlace ? "the swap didn't happen" : "the field was cleared or changed around it",
                       inField: inPlace)
        }
    }

    /// Checks the write that just ended `held`'s draft, in the same turn
    /// (`DraftCheck`). `written`: the written text it put in, which Undo
    /// takes out once the field is known to hold it.
    private func startCheck(_ held: KeyboardDraft, typed: String, ending: DraftCheck.Ending, written: String?,
                            kept: String? = nil) {
        let place = draftPlace
        let check = DraftCheck(before: held.before, after: held.after, typed: typed, draft: held.text,
                               ending: ending, timing: DraftCheck.timing)
        verify(check, in: held.documentID) { [weak self] outcome, left in
            guard let self else { return }
            let lesson = outcome.lesson(swappedIn: written != nil)
            if lesson.endsSession { self.failedSessions.insert(held.documentID) }
            if let place, lesson.placeClean { self.store.draftPlaces.noteClean(place) }
            if let place, lesson.placeFailed { self.store.draftPlaces.noteFailure(place, session: held.documentID) }
            switch outcome {
            case .clean, .repaired, .refusedAndRecovered:
                if let written, !left {
                    self.confirm(written, before: held.before, after: held.after, previews: held.replacementPreviews,
                                 document: held.documentID)
                } else if let kept {
                    self.reportKept(held, because: kept, inField: !left)
                }
            case .refused, .unconfirmed, .stopped:
                self.deliveryFailed(outcome, ids: held.parts.map(\.id), isFinal: written != nil)
            }
        }
    }

    private func confirm(_ written: String, before: String, after: String, previews: [String], document: UUID) {
        editor?.recordDictation(inserted: written)
        onDidInsertDictation?(written, before, after)
        for preview in previews { showDraftFeedback(preview, document: document, confirmed: true) }
    }

    private func deliveryFailed(_ outcome: DraftCheck.Outcome, ids: [UUID], isFinal: Bool) {
        let reason: String
        switch outcome {
        case .refused: reason = isFinal ? "the field refused the final text" : "the field refused the draft"
        case .stopped(let detail): reason = detail
        default: reason = isFinal ? "the field didn't confirm the final text" : "the field didn't confirm the draft"
        }
        store.reportKeptDrafts(ids, reason: reason, inField: false)
        showKept(reason, inField: false)
    }

    /// Only a host report can enable Undo and learning. An unconfirmed
    /// write may not be there, so Undo could delete the user's own words.
    private func verify(_ check: DraftCheck, in document: UUID, completion: @escaping (DraftCheck.Outcome, Bool) -> Void) {
        guard let controller else { return }
        checker = DraftChecker(check, in: controller, documentID: document) { [weak self] outcome in
            guard let self, let checker = self.checker else { return }
            let trace = checker.trace.joined(separator: ", ")
            let took = Int(Date().timeIntervalSince(checker.startedAt) * 1000)
            let left = checker.abandoned || self.documentID != document
            self.checker = nil
            completion(outcome, left)
            if checker.deleted && outcome != .repaired { self.flash(Self.partLeftNotice, for: 4, isProblem: true) }
            KeyboardLog.note("[\(self.instanceTag)] draft check: \(outcome) in \(took) ms (\(trace))")
            #if DEBUG && targetEnvironment(simulator)
            DraftProbe.shared.record(["event": "check", "outcome": "\(outcome)", "tookMs": took, "trace": trace])
            #endif
            if left { self.editor?.dropHeld() } else { self.editor?.releaseHeld() }
            self.onDraftChange?()
        }
        checker?.start()
    }

    /// A draft whose written text will not come here stays as heard: the
    /// keyboard moved to another field (whose host has committed it already)
    /// or has been in none for `moveGap`, the dictation ended without it, or
    /// the app stopped answering.
    private func dropDraftIfOver() {
        guard let held = draft else { return }
        let moved = documentID.map { $0 != held.documentID } ?? (session == nil)
        let expired = Date().timeIntervalSince(held.typedAt) > Self.draftLimit
        // Published and waiting for this keyboard to be in a field again.
        let writtenWaits = snapshot.delivery.map {
            held.holds($0.replacesDraft) && $0.isPending(handledID: store.insertedDeliveryID)
        } ?? false
        // Whatever the app shows now: a part's dictation may be written in
        // the background behind a later one, which may be recording.
        let writing = Set(snapshot.writingDrafts ?? []).union([snapshot.draft?.id].compactMap { $0 })
        let ended = !held.parts.contains { $0.written == nil && writing.contains($0.id) }
        guard moved || expired || (!writtenWaits && (!appAlive || ended)) else { return }
        keepDraft(.alone, because: moved ? "the keyboard moved to another field" : "no written text came", moved: moved)
    }

    /// The fitting `insert` does, for a draft and its written text alike,
    /// in this field.
    private func fit() -> KeyboardDraft.Fit {
        let proxy = controller?.textDocumentProxy
        let returnKey = proxy?.returnKeyType ?? nil, takesProse = fieldTakesProse, host = session?.host
        return { text, before, after in
            SurroundingText(before: before, after: after,
                            kind: Self.fieldKind(before: before, returnKey: returnKey, takesProse: takesProse, host: host))
                .fitted(text)
        }
    }

    /// What a line break does in the field (`FieldKind`). A keyboard can't
    /// ask whether a field takes more than one line, so only text before the
    /// cursor with a line break in it proves a document. A line break the
    /// keyboard types does what the return key does, so a return key that
    /// submits or sends (Go, Search, Next, Send) or a field for an address
    /// or a code is one line. A chat app's field without such a key stays
    /// unknown: the layout's own breaks only.
    nonisolated static func fieldKind(before: String, returnKey: UIReturnKeyType?, takesProse: Bool,
                                      host: String?) -> FieldKind? {
        if !takesProse || returnKey.map(submittingReturnKeys.contains) == true { return .singleLine }
        guard before.contains(where: \.isNewline), FieldKind.document.inApp(host) == .document else { return nil }
        return .document
    }

    nonisolated private static let submittingReturnKeys: Set<UIReturnKeyType> = [
        .go, .google, .join, .next, .route, .search, .send, .yahoo, .emergencyCall, .continue,
    ]

    private func showNoticeIfNeeded() {
        guard let fresh = snapshot.notice, fresh.id != shownNoticeID,
              Date().timeIntervalSince(fresh.createdAt) < 10 else { return }
        shownNoticeID = fresh.id
        flash(fresh.text, for: 4, isProblem: true)
    }

    /// Fits the new text to the text around the cursor, as the Mac does
    /// (`SurroundingText.fitted`): the space or line break before it, a
    /// capital at the start of a sentence, punctuation the field already has
    /// dropped, and the gap after it. As written when the host shows none of
    /// a field that has text.
    @discardableResult
    private func insert(_ text: String) -> (fitted: String, before: String, after: String)? {
        guard controller?.textDocumentProxy != nil, !text.isEmpty else { return nil }
        // Every typed result (a delivery or Paste last) settles the dictation before
        // it first, so the new text never reads as an edit of the old one.
        onWillInsertDictation?()
        // Before the text around the cursor is read, which then has the draft in it.
        keepDraft(.beforeEdit, because: "this keyboard typed other text")
        let surrounding = surroundingText()
        let fitted = surrounding?.fitted(text) ?? LineStart.dropped(from: text)
        editor?.type(fitted)
        return (fitted, surrounding?.before ?? "", surrounding?.after ?? "")
    }

    /// The text around the cursor for the writing model: from prose fields
    /// only, never a code, number or address field.
    private func textForWriter() -> SurroundingText? {
        fieldTakesProse ? surroundingText() : nil
    }

    /// The text around the cursor (`SurroundingText(keyboardBefore:)`).
    private func surroundingText() -> SurroundingText? {
        guard let proxy = controller?.textDocumentProxy else { return nil }
        let before = textBeforeWithDraft ?? proxy.documentContextBeforeInput
        return SurroundingText(keyboardBefore: before, after: proxy.documentContextAfterInput, fieldHasText: proxy.hasText,
                               kind: Self.fieldKind(before: before ?? "", returnKey: proxy.returnKeyType,
                                                    takesProse: fieldTakesProse, host: session?.host))
    }
}

/// Keyboard events for the app's Session log.
enum KeyboardLog {
    static func note(_ line: String) {
        SharedStore.shared.appendKeyboardLog(line)
    }
}
