#if os(macOS)
import AppKit
import Foundation
import VoiceIQBridge

/// The 3-tier ladder with the two guards that fix Wispr's most-reported bugs:
///
///   guard 1: another app has focus → offer the result on the clipboard (F17)
///   guard 2: a password field is focused → refuse entirely, no clipboard
///            leak (F18)
///
///   tier 1: AX kAXSelectedTextAttribute with read-back verification
///   tier 2: pasteboard + synthesized ⌘V with guarded restore, or typed key
///           events where ⌘V fails (TypingInserter)
///   tier 3: text left on the clipboard, visible hint
public struct InsertionCoordinator: TextInserting {
    private let paster: PasteInserter

    @MainActor
    public init() {
        self.paster = .shared
    }

    /// The result as it should land next to the text already in the target
    /// field: spaced, capitalized and punctuated for where the cursor is, on
    /// a new line or paragraph when the writing model asked for one and the
    /// field takes it. Unchanged, without such a line break, when the field
    /// cannot be read. Run it before `insert`, so whoever tracks the insert
    /// sees the text that landed.
    @MainActor
    public static func fitted(_ text: String, context: DictationContext, isDraft: Bool = false) -> String {
        guard let element = AXInserter.focusedElement(context: context, isDraft: isDraft),
              var surrounding = AXInserter.surroundingText(of: element) else { return LineStart.dropped(from: text) }
        surrounding.kind = AXInserter.fieldKind(of: element, context: context)
        return surrounding.fitted(text)
    }

    /// A plain guarded ⌘V, for writing over a selection the caller set
    /// and checked (`FieldDraft`). A draft's text never stays on the
    /// clipboard: the user's clipboard comes back on the fixed timer.
    @MainActor
    public func paste(_ text: String, stillSelected: @escaping @MainActor () -> Bool) async -> Bool {
        await paster.paste(text, waitsForRead: false, stillSelected: stillSelected)
    }

    /// Waits out the last paste's read-back and clipboard restore (up to
    /// about 2.4 s when a dictation's paste is read late or seems missed), so a paste after it posts
    /// without waiting.
    @MainActor
    public func finishPendingPaste() async {
        await paster.finishPendingRestore()
    }

    @MainActor
    public func insert(_ text: String, context: DictationContext) async -> InsertionOutcome {
        await insertReportingTier(text, context: context).outcome
    }

    /// `insert`, saying whether the text went in by Accessibility (tier 1),
    /// which was then verified, or by a paste or typing. With
    /// `isDraft` true, a paste the field never shows is neither
    /// copied nor announced (a draft's caller handles that itself), and
    /// the pasted text never stays on the clipboard. When
    /// `stillWanted` turns false while Accessibility was tried, nothing more
    /// is typed or pasted, and nothing is copied.
    @MainActor
    public func insertReportingTier(_ text: String, context: DictationContext,
                                    isDraft: Bool = false,
                                    stillWanted: @escaping @MainActor () -> Bool = { true }) async
        -> (outcome: InsertionOutcome, byAccessibility: Bool) {
        // Before the guards, so the frontmost app and the field they check
        // are still the target after waiting out an earlier paste.
        await paster.finishPendingRestore()
        // A draft's text that misses stays off the clipboard: its written
        // text comes next, and the user's clipboard is theirs.
        func copy(_ text: String) {
            if !isDraft { paster.copyOnly(text) }
        }
        // Guard 2: a password field — the transcript stays in History only.
        if PasswordField.isFocused {
            Log.insertion.warning("password field focused at insert time — refusing (text in History only)")
            return (.blockedSecureField, false)
        }

        // Guard 1: is the user still where they started dictating?
        let frontmost = NSWorkspace.shared.frontmostApplication
        if let expectedPID = context.targetPID, let frontmost, frontmost.processIdentifier != expectedPID {
            Log.insertion.info("frontmost changed (\(context.targetAppName ?? "?", privacy: .private) → \(frontmost.localizedName ?? "?", privacy: .private)) — no blind paste")
            copy(text)
            return (.frontmostChanged, false)
        }

        // The field the text is about to go into, taken before any tier
        // waits: Return goes only to this field.
        let returnTarget = !isDraft && ReturnAfterPaste.isWanted(for: context)
            ? AXInserter.focusedElement(context: context, isDraft: false) : nil

        // The user can move the cursor while recording. After Stop, never
        // replace a new selection or follow focus to a different field.
        func sameTarget() -> Bool {
            guard stillWanted() else { return false }
            if let pid = context.targetPID, NSWorkspace.shared.frontmostApplication?.processIdentifier != pid { return false }
            guard let target = context.focusedField?.stoppedIn else {
                // Manual Paste last has no recording. A dictation whose
                // Stop target couldn't be identified must not follow focus.
                guard context.recordingEndedAt == nil else { return false }
                guard let returnTarget else { return true }
                guard let current = AXInserter.focusedElement(context: context, isDraft: false) else { return false }
                return CFEqual(returnTarget, current)
            }
            guard let current = AXInserter.focusedElement(context: context, isDraft: isDraft) else { return false }
            let now = PasteCheck.reading(of: current)
            return Self.canInsert(stopped: target.reading, current: now)
        }
        // Tier 1: AX direct insertion.
        switch await AXInserter.insert(text, context: context, isDraft: isDraft, stillWanted: sameTarget) {
        case .unconfirmed:
            // A draft has its own longer read-back and ledger.
            return (isDraft ? .inserted : .unconfirmed, true)
        case .landed:
            Log.insertion.info("inserted via AX")
            // The write doesn't scroll the field to the new text as typing does.
            if let focused = AXInserter.focusedElement(context: context, isDraft: isDraft) {
                await ScrollToCaret.ensureVisible(focused, context: context)
            }
            await ReturnAfterPaste.pressIfWanted(context: context, target: returnTarget)
            return (.inserted, true)
        case .focusElsewhere:
            // PROVEN focus theft — a blind ⌘V would paste into the thief.
            // Same treatment as the frontmost-changed guard: chip, never blind.
            // Unless the thief may be a password field: nothing is copied then.
            if PasswordField.isFocused { return (.blockedSecureField, false) }
            copy(text)
            return (.frontmostChanged, false)
        case .targetChanged, .notATextField:
            if PasswordField.isFocused { return (.blockedSecureField, false) }
            copy(text)
            return (.fellBackToClipboard, false)
        case .passwordField:
            Log.insertion.warning("password field focused at insert time — refusing (text in History only)")
            return (.blockedSecureField, false)
        case .notPossible:
            break
        }

        guard stillWanted() else {
            Log.insertion.info("no longer wanted after the Accessibility attempt — not pasted")
            return (.fellBackToClipboard, false)
        }
        // A draft's paste that started meanwhile is waited out first, so
        // the checks below are the last before this paste posts.
        await paster.finishPendingRestore()
        // Guard 2 re-check, before guard 1 copies anything: Tab to a
        // password field, or a switch to a password manager, during the attempt.
        if PasswordField.isFocused {
            Log.insertion.warning("password field focused after the AX attempt — refusing (text in History only)")
            return (.blockedSecureField, false)
        }

        // Guard 1 re-check: the AX attempt takes up to ~350ms — a ⌘Tab in that
        // window would land the ⌘V in the wrong app (production pass 2).
        if let expectedPID = context.targetPID,
           let nowFront = NSWorkspace.shared.frontmostApplication,
           nowFront.processIdentifier != expectedPID {
            Log.insertion.info("frontmost changed during AX attempt — no blind paste")
            copy(text)
            return (.frontmostChanged, false)
        }

        guard sameTarget() else {
            if PasswordField.isFocused { return (.blockedSecureField, false) }
            copy(text)
            return (.fellBackToClipboard, false)
        }
        let drawsOwnText = PasteCheck.drawsOwnText(page: context.focusedField?.pageURL)
        let before = drawsOwnText ? nil : PasteCheck.focusedReading(context: context, isDraft: isDraft)
        // Tier 2a: apps where ⌘V fails get the text typed instead. Posting
        // every key is no more a receipt than posting a paste.
        let bundleURL = context.targetPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleURL }
        if let mode = TypingInserter.mode(bundleID: context.targetAppBundleID, bundleURL: bundleURL) {
            switch await TypingInserter.type(text, mode: mode, targetPID: context.targetPID, stillTarget: sameTarget) {
            case .typed:
                Log.insertion.info("typed instead of pasting (\(String(describing: mode), privacy: .public))")
                let sent = mode == .paced ? TypingInserter.plain(text) : text
                guard let before, await PasteCheck.watch(before: before, context: context, isDraft: isDraft,
                                                        text: sent, postedAt: Date()) == .landed else {
                    return (.unconfirmed, false)
                }
                await ReturnAfterPaste.pressIfWanted(context: context, target: returnTarget)
                return (.inserted, false)
            case .stopped(let rest):
                // The user switched apps part way: the rest must not land
                // there, and the part already typed must not be pasted twice.
                if PasswordField.isFocused { return (.blockedSecureField, false) }
                copy(rest)
                return (.frontmostChanged, false)
            case .unsupported:
                // A real ⌘V in the remote session still pastes it.
                copy(text)
                return (.fellBackToClipboard, false)
            }
        }

        // Tier 2: guarded paste. "true" means the ⌘V was POSTED — there is no
        // OS-level delivery receipt for synthetic paste, so a readable field is
        // read back afterwards (PasteCheck) and a certain miss is copied.
        // A draft's paste never leaves its text on
        // the clipboard, so only a dictation's waits for the read.
        let expected = context.targetPID ?? NSWorkspace.shared.frontmostApplication?.processIdentifier
        if await paster.paste(text, waitsForRead: !isDraft, stillSelected: {
            sameTarget() && expected != nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == expected
                && !PasswordField.isFocused
        }) {
            Log.insertion.info("⌘V posted")
            guard let before else {
                // Where the field never shows the paste, nothing proves it
                // landed, so no Return goes in after it.
                return (isDraft ? .inserted : .unconfirmed, false)
            }
            let postedAt = Date()
            // A dictation's paste may be offered lazily, and an app may read
            // it as late as `PasteInserter.readDeadline`: one more read after
            // that, so a late paste isn't called a miss (which would replace
            // the clipboard the read is about to restore) before it lands.
            let laterReads = !isDraft
                ? [PasteInserter.readDeadline + PasteInserter.afterReadDelay + 0.1] : []
            let check = Task { @MainActor () -> PasteCheck.Verdict in
                await PasteCheck.watch(before: before, context: context, isDraft: isDraft,
                                       text: text, postedAt: postedAt, laterReads: laterReads)
            }
            paster.pasteCheck = check
            // Drafts have a stricter read-back in FieldDraft. For a final,
            // do not flash success, track a user edit or press Return just
            // because the event was posted. Never replay an uncertain paste.
            if isDraft { return (.inserted, false) }
            switch await check.value {
            case .landed:
                await ReturnAfterPaste.pressIfWanted(context: context, target: returnTarget)
                return (.inserted, false)
            case .unknown:
                return (.unconfirmed, false)
            case .missed:
                if PasswordField.isFocused { return (.blockedSecureField, false) }
                copy(text)
                return (.fellBackToClipboard, false)
            }
        }

        // Tier 3: clipboard floor.
        if PasswordField.isFocused { return (.blockedSecureField, false) }
        if NSWorkspace.shared.frontmostApplication?.processIdentifier != expected {
            copy(text)
            return (.frontmostChanged, false)
        }
        copy(text)
        return (.fellBackToClipboard, false)
    }

    static func canInsert(stopped: PasteCheck.Reading?, current: PasteCheck.Reading?) -> Bool {
        guard let current else { return stopped == nil }
        return current.selectionLength == 0 || current == stopped
    }
}
#endif
