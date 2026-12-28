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

    var host: String? { fields.host }

    /// The capture belongs to just this recording. Store its address with
    /// its text, not in a closure reading whichever recording is newest.
    final class Address {
        let field: FieldIdentity?
        let stoppedAt: Date?
        init(field: FieldIdentity?, stoppedAt: Date?) {
            self.field = field
            self.stoppedAt = stoppedAt
        }
    }

    func capture(_ text: SurroundingText?) {
        fields.text.set(Address(field: destination, stoppedAt: fields.stoppedAt), surroundingText: text)
    }

    /// The text goes where Stop was tapped. Stopped from outside a keyboard
    /// (Dynamic Island, Action button, a call), it goes back to where it
    /// started.
    var destination: FieldIdentity? { fields.stoppedIn ?? fields.origin }
}

/// Hands results to the keyboard. The keyboard does the actual typing.
@MainActor
final class KeyboardInserter: TextInserting {
    var onDeliver: ((Delivery) -> Void)?
    /// Publishes a draft for the keyboard (`SessionSnapshot.draft`), or
    /// withdraws it with nil.
    var onDraft: ((Delivery?) -> Void)?
    /// Says a typed draft's written text is still to come, or no longer is
    /// (`SessionSnapshot.writingDrafts`).
    var onWriting: ((UUID, Bool) -> Void)?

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
        await publish(text, context: context, replacing: nil)
        return .inserted
    }

    fileprivate func publish(_ text: String, context: DictationContext, replacing draftID: UUID?) async {
        let store = SharedStore.shared
        // Only one delivery fits in the snapshot. Wait for its receipt,
        // including for plain results and while the host checks a swap.
        // A genuinely absent keyboard must not block the next field forever.
        store.reloadFromDisk()
        while let waiting = store.snapshot.delivery, waiting.isPending(handledID: store.insertedDeliveryID),
              Date().timeIntervalSince(waiting.createdAt) < 2.5, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(40))
            store.reloadFromDisk()
        }
        guard !Task.isCancelled else { return }
        let address = context.focusedField?.element as? DictationTarget.Address
        onDeliver?(Delivery(text: text, destination: address?.field,
                            stoppedAt: address?.stoppedAt ?? context.recordingEndedAt, replacesDraft: draftID))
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
        guard Self.offersDrafts, let address = context.focusedField?.element as? DictationTarget.Address,
              address.field?.documentID != nil else { return nil }
        return KeyboardTextDraft(inserter: self, context: context)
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
    private let context: DictationContext

    init(inserter: KeyboardInserter, context: DictationContext) {
        self.inserter = inserter
        self.context = context
    }

    func show(_ text: String) async -> DraftShown {
        guard !ended, offered == nil, draftID == nil,
              let destination = (context.focusedField?.element as? DictationTarget.Address)?.field else {
            return .notInserted
        }
        let draft = Delivery(text: text, destination: destination)
        offered = draft
        // Before the offer: a keyboard may keep the draft at once.
        if let sessionID = context.sessionID { inserter.noteOffered(draft.id, .init(sessionID: sessionID, heard: text)) }
        inserter.onDraft?(draft)
        let deadline = draft.createdAt.addingTimeInterval(Delivery.draftWait)
        while !ended, Date() < deadline, store.typedDraftID != draft.id, store.declinedDraftID != draft.id {
            try? await Task.sleep(for: .milliseconds(20))
            store.reloadFromDisk()
        }
        // A declined draft still has a preview. Keep its ID through the
        // final delivery so the keyboard can retire just that preview.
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
        await inserter.publish(text, context: context, replacing: draftID)
        return true
    }

    /// Retract the offer immediately, before another keyboard poll takes it.
    func stopShowing() { end() }

    func end() {
        guard !ended else { return }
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
