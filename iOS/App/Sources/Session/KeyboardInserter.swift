import Foundation
import VoiceIQBridge
import VoiceIQCore

/// Where the dictation in progress came from and where its text goes.
@MainActor
final class DictationTarget {
    struct Fields: Equatable {
        /// The app Dictate was tapped in, for History and the writing model.
        var host: String?
        /// The field Dictate was tapped in.
        var origin: FieldIdentity?
        /// The field Stop was tapped in, when a keyboard stopped it.
        var stoppedIn: FieldIdentity?
        /// When the user stopped it, from a keyboard or from outside one.
        var stoppedAt: Date?
        /// The text around the cursor where the text goes, for the writing
        /// model (`DictationContext.focusedField`): read at Dictate, then
        /// at Stop when a keyboard stopped it.
        var text = FocusedFieldCapture()
    }

    var fields = Fields()

    /// The dictation in progress skipped the on-device model for lack of
    /// free memory (`LocalTranscriber.Start.notEnoughMemory`).
    var skippedModelForMemory = false

    var host: String? { fields.host }

    /// The text goes where Stop was tapped. Stopped from outside a keyboard
    /// (Dynamic Island, Action button, a call), it goes back to where it
    /// started.
    var destination: FieldIdentity? { fields.stoppedIn ?? fields.origin }
}

/// Hands results to the keyboard. The keyboard does the actual typing.
@MainActor
final class KeyboardInserter: TextInserting {
    /// Publishes the written text; the second value names the draft it
    /// replaces, when a keyboard typed one.
    var onDeliver: ((String, UUID?) -> Void)?
    /// Publishes a draft for the keyboard (`SessionSnapshot.draft`), or
    /// withdraws it with nil.
    var onDraft: ((Delivery?) -> Void)?
    /// Says a typed draft's written text is still to come, or no longer is
    /// (`SessionSnapshot.writingDrafts`).
    var onWriting: ((UUID, Bool) -> Void)?
    /// Where the dictation in progress goes (`DictationTarget.destination`).
    var destination: (() -> FieldIdentity?)?

    /// A draft offered to a keyboard: its dictation's History row and the
    /// transcript it held, for when the keyboard reports it kept as heard
    /// (`SharedStore.keptDrafts`).
    struct OfferedDraft {
        let sessionID: UUID
        let heard: String
    }
    /// In this process only, the newest few.
    private var offeredDrafts: [UUID: OfferedDraft] = [:]
    private var offeredOrder: [UUID] = []

    fileprivate func noteOffered(_ draftID: UUID, _ draft: OfferedDraft) {
        offeredDrafts[draftID] = draft
        offeredOrder.append(draftID)
        while offeredOrder.count > 16 { offeredDrafts[offeredOrder.removeFirst()] = nil }
    }

    /// The offered draft `draftID`, once: a second report of it is ignored.
    func takeOfferedDraft(_ draftID: UUID) -> OfferedDraft? {
        offeredDrafts.removeValue(forKey: draftID)
    }

    func insert(_ text: String, context: DictationContext) async -> InsertionOutcome {
        onDeliver?(text, nil)
        return .inserted
    }

    /// On. The swap is one insert over the marked draft (`KeyboardDraft`),
    /// tried in the iOS 27 Simulator, not yet on a device. The first swap
    /// deleted the draft key by key and, in Messages, took the earlier
    /// dictation and typed text with it (2026-11-28).
    static let offersDrafts = true

    /// A draft when the dictation goes back to a keyboard's input session,
    /// in any app. Whether it goes in is the keyboard's call
    /// (`KeyboardModel.typeDraftIfNeeded`): where it won't type one, it says
    /// so at once (`SharedStore.declinedDraftID`) and the written text is
    /// typed once, as a plain result.
    func draft(context: DictationContext) async -> TextDraft? {
        guard Self.offersDrafts, let destination = destination?(), destination.documentID != nil else { return nil }
        return KeyboardTextDraft(inserter: self, sessionID: context.sessionID)
    }
}

/// The app's half of a draft: it offers the transcript in the snapshot,
/// waits a moment for the keyboard to say it typed it, then withdraws it,
/// so it is never typed late. The keyboard swaps it for the written text,
/// or leaves it as heard when it can't find it for certain.
@MainActor
private final class KeyboardTextDraft: TextDraft {
    private let inserter: KeyboardInserter
    private let store = SharedStore.shared
    /// The draft in the snapshot, until it is withdrawn.
    private var offered: Delivery?
    /// The draft this dictation offered, which its written text names.
    private var draftID: UUID?
    private var ended = false
    /// The dictation's History row (`DictationContext.sessionID`).
    private let sessionID: UUID?

    init(inserter: KeyboardInserter, sessionID: UUID?) {
        self.inserter = inserter
        self.sessionID = sessionID
    }

    func show(_ text: String) async -> DraftShown {
        guard !ended, offered == nil, draftID == nil, let destination = inserter.destination?() else {
            return .notInserted
        }
        let draft = Delivery(text: text, destination: destination)
        offered = draft
        // Before the offer: a keyboard may keep the draft at once.
        if let sessionID { inserter.noteOffered(draft.id, .init(sessionID: sessionID, heard: text)) }
        inserter.onDraft?(draft)
        let deadline = draft.createdAt.addingTimeInterval(Delivery.draftWait)
        while !ended, Date() < deadline, store.typedDraftID != draft.id, store.declinedDraftID != draft.id {
            try? await Task.sleep(for: .milliseconds(20))
            store.reloadFromDisk()
        }
        if store.declinedDraftID == draft.id {
            // The keyboard won't type it here: the written text goes in once,
            // by the dictation's own insert.
            SessionDiagnostics.note("draft declined by the keyboard after \(Int(Date().timeIntervalSince(draft.createdAt) * 1000)) ms")
            withdraw()
            return .notInserted
        }
        // Before the offer goes, so a keyboard that typed it never sees the
        // draft as neither offered nor being written.
        if !ended { inserter.onWriting?(draft.id, true) }
        withdraw()
        guard !ended else { return .notInserted }
        // Whether or not a keyboard said it typed the draft, the written
        // text comes naming it, from this dictation alone: a keyboard holding
        // it swaps it (also one whose report came late), and any other types
        // the written text as a plain result. So it is never typed beside
        // the draft, and no other dictation's text can carry its name.
        draftID = draft.id
        store.reloadFromDisk()
        let confirmed = store.typedDraftID == draft.id
        SessionDiagnostics.note(confirmed ? "draft typed by the keyboard" : "draft not confirmed by a keyboard in time")
        // Unconfirmed, the written text takes the dictation's insert turn.
        return confirmed ? .shown : .pending
    }

    func replace(with text: String) async -> Bool {
        // The keyboard can't take a draft back out; it stays as heard.
        guard let draftID, !text.isEmpty else { return false }
        // The snapshot holds one result. One naming another draft that no
        // keyboard has handled yet would be lost under this one, and that
        // draft would stay as heard: a keyboard takes it first.
        let deadline = Date().addingTimeInterval(Delivery.draftWait)
        store.reloadFromDisk()
        // Only for one just sent: an older one only offered in another
        // field stays pending for an hour.
        while Date() < deadline, let waiting = store.snapshot.delivery, waiting.replacesDraft != nil,
              waiting.replacesDraft != draftID, waiting.isPending(handledID: store.insertedDeliveryID),
              Date().timeIntervalSince(waiting.createdAt) < Delivery.draftWait {
            try? await Task.sleep(for: .milliseconds(50))
            store.reloadFromDisk()
        }
        // The keyboard does the swap, leaves the draft as heard, or types
        // the text as a plain result where no draft went in.
        inserter.onDeliver?(text, draftID)
        return true
    }

    /// The keyboard types a draft on its own once offered; nothing to stop here.
    func stopShowing() {}

    func end() {
        ended = true
        withdraw()
        if let draftID { inserter.onWriting?(draftID, false) }
    }

    private func withdraw() {
        guard offered != nil else { return }
        offered = nil
        inserter.onDraft?(nil)
    }
}
