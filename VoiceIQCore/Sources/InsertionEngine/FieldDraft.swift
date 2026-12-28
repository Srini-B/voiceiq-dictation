#if os(macOS)
import AppKit
import Carbon.HIToolbox
import ApplicationServices
import Foundation
import VoiceIQBridge

/// The spinner's size in points, shared with the app's overlay.
public enum DraftOverlaySize {
    public static let spinner: CGFloat = 16
}

/// What the app draws over the target field while a draft is in it: a
/// spinner at the cursor until the transcript lands, then a line under it.
/// Rects are in AppKit screen coordinates, already kept inside the field.
@MainActor
public protocol DraftMarking: AnyObject {
    func showSpinner(at caret: CGRect)
    func underline(_ lines: [CGRect])
    func highlight(_ lines: [CGRect])
    func clear()
}

/// The Mac's draft: the transcript goes in through the usual ladder, is
/// found again by Accessibility, underlined, and swapped for the written text
/// by selecting exactly its range and writing over it.
///
/// Only fields that say what they hold and where their cursor is take a
/// draft (`begin` returns nil otherwise, and the dictation pastes once as
/// before): terminals, typed-in apps, unreadable fields such as Google Docs'
/// canvas, and Press Return after paste all keep the single paste. Every
/// draft in a field is followed through each change to it (`DraftLedger`,
/// one per field, `DraftField`): each dictation swaps only
/// its own range, so earlier dictations' text, written or still a draft,
/// and anything the user typed are never written over, and an edit inside
/// a draft makes it the user's text. Writes to one field take turns. The
/// selection is set and read back before anything is written, and a ⌘V
/// goes only to the focused field. AGIHunt/blurt (MIT) replaces a
/// pasted dictation the same way; this is our own implementation.
@MainActor
public final class FieldDraft: TextDraft {
    private let element: AXUIElement
    private let context: DictationContext
    private let inserter: InsertionCoordinator
    private let marks: DraftMarking
    /// Chromium and Electron fields can report an Accessibility write that
    /// never happened, or a stale value after one that did; their swap is a
    /// verified selection plus ⌘V. So is the swap in any field the draft
    /// itself went into by paste.
    private var usesPasteOnly: Bool
    /// Where this draft is, for learning where drafts fail (`MacDraftPlaces`).
    private let place: DraftPlace?
    private let id = UUID()
    private var field: DraftField?
    /// Why the draft stayed (`TextDraft.keptReason`).
    public private(set) var keptReason: String?
    /// False once the field may hold something other than the transcript
    /// (`TextDraft.keptDraftInField`).
    public private(set) var keptDraftInField = true
    /// The text this dictation left in the field, once shown.
    private var landed: String?
    private var replacementLocation: Int?
    /// The selected text the draft went in over, put back if the draft is
    /// taken out.
    private var replaced = ""

    private var tracking: Task<Void, Never>?
    private var ended = false
    /// Withdrawn before it went in (`stopShowing`).
    private var stopped = false

    /// How long a pasted draft may take to show in the field's value.
    static let landingWait: TimeInterval = 1.5
    /// How often the underline follows the text while the writer runs.
    static let trackingInterval: TimeInterval = 0.15
    /// Above this the field is read too often to follow its drafts cheaply
    /// (a long document); it keeps the single paste.
    static let maxFieldLength = 20_000
    /// Underlines for longer drafts would mean dozens of windows.
    static let maxLines = 30

    private init(element: AXUIElement, context: DictationContext, inserter: InsertionCoordinator,
                 marks: DraftMarking, usesPasteOnly: Bool, place: DraftPlace?) {
        self.element = element
        self.place = place
        self.context = context
        self.inserter = inserter
        self.marks = marks
        self.usesPasteOnly = usesPasteOnly
    }

    /// A draft for the focused field when it can hold one, with the spinner
    /// at its cursor; nil otherwise.
    public static func begin(context: DictationContext, inserter: InsertionCoordinator,
                             marks: DraftMarking) -> FieldDraft? {
        guard !ReturnAfterPaste.isWanted(for: context) else { return nil }
        let bundleID = context.targetAppBundleID
        if let bundleID, AppQuirks.forcePaste.contains(bundleID) { return nil }
        let bundleURL = context.targetPID.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleURL }
        guard TypingInserter.mode(bundleID: bundleID, bundleURL: bundleURL) == nil else { return nil }
        guard let element = focusedTarget(context: context), !PasswordField.contains(element),
              let reading = PasteCheck.reading(of: element), reading.value.utf16.count <= maxFieldLength else {
            return nil
        }
        var role: CFTypeRef?
        if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
           let role = role as? String, AXInserter.rolesWithoutText.contains(role) {
            return nil
        }
        // A place where a swap failed for the field's own reason takes the
        // written text alone (`MacDraftPlaces`).
        let place = DraftPlace(bundleID: bundleID, pid: context.targetPID, isBrowser: BrowserPageURL.isBrowser(bundleID),
                               page: context.focusedField?.pageURL,
                               kind: AXInserter.fieldKind(of: element, context: context)?.rawValue ?? role as? String)
        if MacDraftPlaces.shared.skips(place) || PasteCheck.drawsOwnText(page: context.focusedField?.pageURL) { return nil }
        // Monaco (VS Code for the web) in Safari ignores a selection set by
        // Accessibility, so the swap's ⌘V lands at Monaco's own cursor and
        // the field holds both texts (measured 2026-12-01; Chrome's Monaco
        // swaps).
        if bundleID?.hasPrefix("com.apple.Safari") == true, isMonaco(element) { return nil }
        // A browser page's field whose offsets index another text than its
        // value, or a caret the text marker puts on an empty line before a
        // line break, can't be swapped exactly: the written text goes in once
        // (#245).
        let web = isChromiumOrElectron(bundleID: bundleID, bundleURL: bundleURL)
            || BrowserPageURL.isBrowser(bundleID) || isInWebArea(element)
        var selectable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextRangeAttribute as CFString, &selectable) == .success,
              selectable.boolValue else { return nil }
        if web, PasteCheck.offsetsAreAmbiguous(element, reading) {
            Log.insertion.info("draft: none here — the field's offsets can't place one")
            return nil
        }
        let draft = FieldDraft(element: element, context: context, inserter: inserter, marks: marks,
                               usesPasteOnly: web,
                               place: place)
        if let caret = caretRect(in: element, at: reading.caret, of: reading.value),
           let clip = visibleFrame(of: element), let spot = spinnerSpot(for: caret, in: clip) {
            marks.showSpinner(at: spot)
        }
        return draft
    }

    static func canFixTypedText(role: String?, subrole: String?, secureInput: Bool, webArea: Bool?) -> Bool {
        webArea != nil && !secureInput && (role == "AXTextField" || role == "AXTextArea")
            && !PasswordField.matches(role: role, subrole: subrole)
    }

    static func typedInput(_ text: String, mayPost: Bool) -> TranscriptionResult? {
        guard mayPost, text.utf16.count <= maxFieldLength, text.contains(where: { !$0.isWhitespace }) else { return nil }
        return TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "typed")
    }

    static func keepingTypedLines(_ original: String, written: String) -> String? {
        guard written.contains(where: { !$0.isWhitespace }) else { return nil }
        guard original.contains(where: \.isNewline) else { return written }
        var lines = original.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        var replacements = written.split(whereSeparator: \.isNewline).filter { !$0.allSatisfy(\.isWhitespace) }.makeIterator()
        var changed = false
        for index in lines.indices where !lines[index].allSatisfy(\.isWhitespace) {
            guard let replacement = replacements.next() else { return nil }
            if lines[index] == replacement { continue }
            changed = true
            lines[index] = replacement
        }
        guard replacements.next() == nil else { return nil }
        return changed ? lines.joined(separator: "\n") : original
    }

    /// Chromium counts <br> but not block boundaries in its selection offsets.
    /// Find the end in that coordinate space, not in AXValue's.
    static func selectionText(for value: String, prefix: (Int) -> String?) -> String? {
        let characters = value.filter { !$0.isNewline }
        var lower = characters.utf16.count
        var upper = maxFieldLength + 1
        while lower < upper {
            let middle = (lower + upper + 1) / 2
            if prefix(middle)?.utf16.count == middle {
                lower = middle
            } else if middle < upper, prefix(middle + 1)?.utf16.count == middle + 1 {
                // AX can reject a range ending between the two halves of a surrogate pair.
                lower = middle + 1
            } else {
                upper = middle - 1
            }
        }
        guard lower <= maxFieldLength, let text = prefix(lower), text.utf16.count == lower,
              text.filter({ !$0.isNewline }).utf8.elementsEqual(characters.utf8) else { return nil }
        return text
    }

    /// A single paste keeps the original in the host app's undo stack.
    public static func fixTypedText(in app: NSRunningApplication, using service: CloudTranscriptionService,
                                    active: @escaping @MainActor () -> Bool, onDelay: @escaping @MainActor () -> Void) async -> Bool {
        guard active(), KeystrokeAccess.mayPost, app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              NSWorkspace.shared.frontmostApplication == app, !IsSecureEventInputEnabled(), !PasswordField.isFocused else { return false }
        let pid = app.processIdentifier
        let started = Date()
        let chromium = ScreenNameSampler.isChromium(pid)
        let wake = chromium && ScreenNameSampler.webTreeIsOpen(pid) == false
        defer {
            if wake, !ScreenNameSampler.switchOff(pid) {
                Task.detached { _ = ScreenNameSampler.switchOff(pid) }
            }
        }
        if wake {
            guard await ScreenNameSampler.openWebTree(pid),
                  active(), !PasteCheck.userActed(since: started), NSWorkspace.shared.frontmostApplication == app else { return false }
        }
        guard let element = AXInserter.focusedTextField(pid: pid), let web = webAreaMembership(element) else { return false }
        let context = DictationContext(targetAppBundleID: app.bundleIdentifier, targetPID: app.processIdentifier)
        func safeFocus() -> Bool {
            guard !PasswordField.isFocused, let current = focusedTarget(context: context),
                  sameFocus(element, app: current, system: AXInserter.focusedElement(targetPID: app.processIdentifier)) else { return false }
            var role: CFTypeRef?, subrole: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role) == .success else { return false }
            let status = AXUIElementCopyAttributeValue(current, kAXSubroleAttribute as CFString, &subrole)
            guard status == .success || status == .attributeUnsupported || status == .noValue else { return false }
            let membership = webAreaMembership(element)
            return membership == web && canFixTypedText(role: role as? String, subrole: subrole as? String,
                                                        secureInput: IsSecureEventInputEnabled(), webArea: membership)
        }
        guard active(), safeFocus(), let original = PasteCheck.reading(of: element),
              original.value.utf16.count <= maxFieldLength, original.value.contains(where: { !$0.isWhitespace }) else { return false }
        let needsCopy = web && original.value.contains(where: \.isNewline)
            && (chromium || isChromiumOrElectron(bundleID: app.bundleIdentifier, bundleURL: app.bundleURL))
        let selection: String
        if needsCopy {
            guard let text = selectionText(for: original.value, prefix: { PasteCheck.string(of: element, upTo: $0) }) else { return false }
            selection = text
        } else {
            selection = original.value
        }
        guard SurroundingText(value: selection, selectionLocation: original.caret,
                              selectionLength: original.selectionLength) != nil else { return false }
        let paster = PasteInserter.shared
        func selectRange(_ start: Int, _ length: Int) -> Bool {
            var range = CFRange(location: start, length: length)
            guard let value = AXValueCreate(.cfRange, &range) else { return false }
            return AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value) == .success
        }
        let length = selection.utf16.count
        func reading() -> PasteCheck.Reading? {
            guard safeFocus(), let now = PasteCheck.reading(of: element), now.value == original.value else { return nil }
            return now
        }
        func wholeField(_ now: PasteCheck.Reading) -> Bool {
            now.caret == 0 && now.selectionLength == length
        }
        func confirmed() -> Bool {
            selectedText(of: element) == selection
        }
        func selected() -> Bool {
            guard active(), let now = reading() else { return false }
            return wholeField(now) && confirmed()
        }
        var changedSelection = false
        func selectAll() async -> Bool {
            await paster.finishPendingRestore()
            guard active(), await typingPaused(), active(), KeystrokeAccess.mayPost,
                  reading() == original, selectRange(0, length) else { return false }
            changedSelection = true
            return await waitForSelection(0, length, holding: original.value, read: {
                guard let now = reading(), now == original || wholeField(now) else { return nil }
                return now
            }, confirmed: confirmed)
        }
        func restoreSelection() {
            if changedSelection, let now = reading(), wholeField(now) { _ = selectRange(original.caret, original.selectionLength) }
            changedSelection = false
        }
        let draft: String
        if needsCopy {
            guard await selectAll(), let plain = await paster.copyParagraphs(matching: original.value, stillSelected: selected) else {
                restoreSelection()
                return false
            }
            restoreSelection()
            guard await waitForSelection(original.caret, original.selectionLength, holding: original.value, read: reading) else { return false }
            draft = plain
        } else {
            draft = original.value
        }
        guard active(), reading() == original, let input = typedInput(draft, mayPost: KeystrokeAccess.mayPost),
              let result = try? await service.write(input, context: context), active(),
              let replacement = keepingTypedLines(draft, written: result.cleanedTranscript) else { return false }
        if replacement == draft { return true }
        guard await selectAll() else { restoreSelection(); return false }
        if needsCopy, await paster.copyParagraphs(matching: original.value, stillSelected: selected) != draft {
            restoreSelection()
            return false
        }
        func landed() -> Bool? {
            correctionChanged(original: original.value, focused: safeFocus(), read: { AXInserter.fieldText(of: element) })
        }
        guard active(), await paster.paste(replacement, waitsForRead: false, webCorrection: web,
                                           stillSelected: selected, landed: landed, onDelay: onDelay) else {
            restoreSelection()
            return false
        }
        return true
    }

    static func correctionChanged(original: String, focused: Bool, read: () -> String?) -> Bool? {
        guard focused, let value = read() else { return nil }
        return value != original
    }

    static func sameFocus(_ original: AXUIElement, app: AXUIElement?, system: AXUIElement?) -> Bool {
        guard let app, let system else { return false }
        return CFEqual(original, app) && CFEqual(original, system)
    }

    public func show(_ text: String) async -> DraftShown {
        guard !ended else { return .notInserted }
        let field = DraftField.open(element)
        self.field = field
        await field.acquire()
        defer { field.release() }
        // An earlier paste may still be restoring the clipboard; wait it out
        // before the checks, so an Esc during the wait stops this draft.
        await inserter.finishPendingPaste()
        guard !ended, !stopped, Self.focusedTarget(context: context).map({ CFEqual($0, element) }) == true,
              let before = field.sync() else {
            marks.clear()
            return .notInserted
        }
        // The user may have typed paragraphs since `begin` checked the
        // offsets (#245).
        if usesPasteOnly, PasteCheck.offsetsAreAmbiguous(element, before) {
            Log.insertion.info("draft: none here — the field's offsets can't place one")
            marks.clear()
            return .notInserted
        }
        let fitted = InsertionCoordinator.fitted(text, context: context)
        replaced = Self.slice(before.value, before.caret, before.selectionLength)
        // Nothing to show (a lone mark fitted away), or a selection of the
        // same text, which a paste would leave as it is and so can't be told
        // from a miss: the written text goes in alone.
        guard !fitted.isEmpty, !DraftSpan.matches(replaced.utf16, fitted.utf16) else {
            marks.clear()
            return .notInserted
        }
        // A withdraw while Accessibility was tried stops the paste after it.
        attemptStartedAt = Date()
        let insert = await inserter.insertReportingTier(fitted, context: context, isDraft: true,
                                                        stillWanted: { [weak self] in
                                                            guard let self, !self.stopped, !self.ended,
                                                                  let current = Self.focusedTarget(context: self.context),
                                                                  CFEqual(current, self.element) else { return false }
                                                            return PasteCheck.reading(of: current) == before
                                                        })
        guard insert.outcome == .inserted else {
            marks.clear()
            // Withdrawn after Accessibility was tried: only a field read
            // unchanged for 0.5 s counts as untouched. A write that shows
            // late, or a field that can no longer be read, may hold the
            // draft, which then stays and is announced.
            if stopped {
                for _ in 0..<10 {
                    guard let now = PasteCheck.reading(of: element), now.value == before.value else { return .lost }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            return .notInserted
        }
        if !insert.byAccessibility { usesPasteOnly = true }
        // A paste lands when the app gets to it; Accessibility catches up
        // after that. Only exactly this insert counts as the draft.
        let deadline = Date().addingTimeInterval(Self.landingWait)
        var changed = false
        var readBack = 0
        while true {
            if let now = PasteCheck.reading(of: element), now.value != field.ledger.value {
                changed = true
                readBack = now.value.utf16.count - before.value.utf16.count
                // AX may expose a partial write before the complete one.
                // Compare each sample to the same pre-write ledger.
                var candidate = field.ledger
                if let span = candidate.add(id, text: fitted, at: before.caret, over: before.selectionLength,
                                            landedIn: now.value) {
                    field.ledger = candidate
                    landed = span.text
                    break
                }
            }
            guard Date() < deadline, !ended else { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        guard landed != nil else {
            marks.clear()
            if changed {
                // A field whose value doesn't read as the draft at the caret
                // (Chromium counts line breaks one way in its value and
                // another in its offsets) does it every time: at its second
                // misread since launch, a place gets no more drafts.
                if failureIsTheField { MacDraftPlaces.shared.misread(place) }
                Log.insertion.debug("draft: inserted \(fitted.utf16.count, privacy: .public) units, the field grew by \(readBack, privacy: .public)")
                Log.insertion.info("draft: went in but not as one exact insert — it stays")
                _ = field.sync()
                keptDraftInField = false
                keptReason = "the draft couldn't be followed in the field"
                return .lost
            }
            // Nothing showed. Let the paste's own read-back finish (quiet for
            // a draft, so the raw text is never offered). Either way the place
            // gets no more drafts. A delayed write can still appear.
            await inserter.finishPendingPaste()
            if let now = PasteCheck.reading(of: element), now.value == before.value {
                refusedByApp()
                // A field can take a paste and still read as before (a
                // terminal clears its input box once it passes the text on):
                // after a ⌘V the written text never goes in beside it.
                Log.insertion.info("draft: the field never showed the write — no more drafts in this place")
                return .unseen
            }
            Log.insertion.info("draft: not seen in the field in time — the written text is in Paste last")
            keptReason = "the draft didn't show in time"
            keptDraftInField = false
            return .lost
        }
        guard !ended else {
            // Ended while it landed: the ledger must not keep it.
            field.forget(id)
            return .shown
        }
        // An Accessibility insert doesn't scroll the field: a single-line
        // field would hide the draft past its right edge.
        await ScrollToCaret.ensureVisible(element, context: context)
        Log.insertion.info("draft: shown in the field")
        drawUnderline()
        tracking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(Self.trackingInterval))
                self?.follow()
            }
        }
        return .shown
    }

    public func replace(with text: String) async -> Bool {
        tracking?.cancel()
        defer { marks.clear() }
        guard let field, landed != nil else {
            keptReason = "the draft wasn't found"
            return false
        }
        await field.acquire()
        defer { field.release() }
        // The draft's own paste may still be restoring the clipboard. Wait it
        // out now, so every check below holds when the ⌘V is posted.
        await inserter.finishPendingPaste()
        // The draft is selected for the swap: a key the user is typing
        // would replace it. Wait for a pause in typing, then read the field
        // as it is; through steady typing the draft stays as heard.
        guard await Self.typingPaused() else {
            Log.insertion.info("draft: the user is typing — kept as it was")
            keptReason = "you were typing"
            return false
        }
        attemptStartedAt = Date()
        let reading = field.sync()
        guard let reading, let span = field.ledger.draft(id) else {
            // Only an edit that left part of the draft says the transcript,
            // as the user made it, is still there.
            let edited = reading != nil && field.ledger.loss(id) == .edited
            keptReason = reading == nil ? "the field couldn't be read"
                : edited ? "the draft was edited before the swap" : "the draft was deleted before the swap"
            keptDraftInField = edited
            Log.insertion.info("draft: \(self.keptReason ?? "", privacy: .public) — kept as it was")
            return false
        }
        // An empty text takes the draft out (`DraftStage.withdraw`): the
        // text it went in over comes back, selected as it was.
        let withdrawing = text.isEmpty
        if !withdrawing { replacementLocation = span.location }
        var around = span.surrounding(in: reading.value)
        around?.kind = AXInserter.fieldKind(of: element, context: context)
        let written = withdrawing ? replaced : around?.fitted(text) ?? LineStart.dropped(from: text)
        // The same text but for a space the field reads back as U+00A0: a
        // paste of it would change nothing.
        guard !DraftSpan.matches(written.utf16, span.text.utf16) else { return true }
        // A field written only by ⌘V can't take the draft out: a Delete
        // posted over it would also delete a key the user typed meanwhile.
        if written.isEmpty, usesPasteOnly {
            Log.insertion.info("draft: no Accessibility write to take it out — kept as it was")
            return false
        }
        guard let expected = span.replacing(in: reading.value, with: written) else {
            keptReason = "the draft wasn't found"
            return false
        }
        let following = Self.slice(reading.value, span.location + span.length,
                                   min(20, reading.value.utf16.count - span.location - span.length))
        let selection = withdrawing && !replaced.isEmpty
            ? (location: span.location, length: replaced.utf16.count)
            : span.selection((reading.caret, reading.selectionLength), afterReplacingWith: written.utf16.count)
        /// The field changed after the write: the swap only when the written
        /// text is where the draft was. A field that reads otherwise (the app
        /// adjusted the text, or a key typed over the selection) is followed
        /// as an edit, and the text in it is not tracked as ours.
        func swapped(_ now: PasteCheck.Reading) async -> Bool? {
            // Taken out (an empty written text) shows only as the exact result.
            // The written text, followed by what followed the draft: a key
            // typed over a draft the written text begins, or a host that
            // inserted beside it, reads otherwise.
            // Read as the field holds them: its space may come back as U+00A0.
            let end = written.utf16.count + span.location
            let held = written.isEmpty ? "" : DraftSpan(location: span.location, text: written).held(in: now.value)
            let placed = written.isEmpty ? now.value == expected
                : held != nil
                    && (following.isEmpty ? now.value.utf16.count == end
                                          : DraftSpan(location: end, text: following).held(in: now.value) != nil)
            if placed, let held {
                field.ledger.replace(id, with: held, landedIn: now.value)
                landed = held
                // Only over what the write left (a caret after the written
                // text, or the written text selected): a caret the user moved
                // since then stays where they put it.
                let leftByWrite = (now.caret == end && now.selectionLength == 0)
                    || (now.caret == span.location && now.selectionLength == written.utf16.count)
                if now.value == span.replacing(in: reading.value, with: held), leftByWrite {
                    _ = await select(selection.location, selection.length)
                }
                await ScrollToCaret.ensureVisible(element, context: context)
                return true
            }
            // Still the draft, selected: the write has not shown yet.
            if span.isIntact(in: now.value) { return nil }
            // The field wrote the text its own way: only its whitespace differs.
            if !written.isEmpty, let loose = span.replacement(from: reading.value, to: now.value, loosely: written) {
                field.ledger.replace(id, with: loose, landedIn: now.value)
                landed = loose
                // As above, over what the write left only, with the field's
                // own length for the written text.
                let looseEnd = span.location + loose.utf16.count
                let leftByWrite = (now.caret == looseEnd && now.selectionLength == 0)
                    || (now.caret == span.location && now.selectionLength == loose.utf16.count)
                if leftByWrite {
                    let after = span.selection((reading.caret, reading.selectionLength),
                                               afterReplacingWith: loose.utf16.count)
                    _ = await select(after.location, after.length)
                }
                await ScrollToCaret.ensureVisible(element, context: context)
                return true
            }
            field.ledger.observe(now.value)
            landed = nil
            Log.insertion.info("draft: the field changed otherwise after the write — left as it is")
            keptReason = "the field changed as the written text went in"
            keptDraftInField = false
            return false
        }
        // The draft is selected and written only while its field is the
        // focused one; an unfocused field's refusal says nothing of the app.
        guard Self.focusedTarget(context: context).map({ CFEqual($0, element) }) == true else {
            Log.insertion.info("draft: its field is no longer focused — kept as it was")
            keptReason = "the field lost focus"
            return false
        }
        /// Puts the user's selection back only while the field still shows
        /// the draft selected as this swap left it: a caret the user moved
        /// meanwhile stays where they put it.
        func restoreIfStillSelected() async {
            guard let now = PasteCheck.reading(of: element), now.value == reading.value,
                  now.caret == span.location, now.selectionLength == span.length else { return }
            _ = await select(reading.caret, reading.selectionLength)
        }
        // A password field took focus meanwhile: nothing is selected or
        // written while it has it.
        guard !PasswordField.isFocused else {
            Log.insertion.info("draft: a password field is focused — kept as it was")
            keptReason = "a password field was focused"
            return false
        }
        guard await select(span.location, span.length, holding: reading.value) else {
            await restoreIfStillSelected()
            // Focused and unchanged, the field itself refused the selection.
            if Self.focusedTarget(context: context).map({ CFEqual($0, element) }) == true,
               PasteCheck.reading(of: element)?.value == reading.value {
                refusedByApp()
                keptReason = "the field refused the selection"
            } else {
                keptReason = "the field changed before the swap"
            }
            Log.insertion.info("draft: the field didn't take the selection — kept as it was")
            return false
        }
        guard stillSelected() else {
            await restoreIfStillSelected()
            keptReason = "the selection changed before the swap"
            return false
        }
        let write = usesPasteOnly ? AXError.attributeUnsupported
            : AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, written as CFTypeRef)
        if write == .success || write == .cannotComplete {
            // An app that took the write may show it late; a ⌘V now could
            // put the text in twice. Wait for it, and never paste after it.
            let deadline = Date().addingTimeInterval(Self.landingWait)
            while Date() < deadline {
                if let now = PasteCheck.reading(of: element), now.value != reading.value,
                   let result = await swapped(now) { return result }
                try? await Task.sleep(for: .milliseconds(40))
            }
            await restoreIfStillSelected()
            if PasteCheck.reading(of: element)?.value == reading.value { refusedByApp() }
            Log.insertion.info("draft: the field took the write but never showed it — kept as it was")
            keptReason = "the field never showed the written text"
            return false
        }
        // Another dictation's paste may have started meanwhile: wait it out
        // here, so `paste` posts right after the checks below.
        await inserter.finishPendingPaste()
        // ⌘V goes to the focused field only, and only while the draft is
        // still exactly what is selected.
        func stillSelected() -> Bool {
            guard !PasswordField.isFocused, Self.focusedTarget(context: context).map({ CFEqual($0, element) }) == true,
                  let selected = PasteCheck.reading(of: element), selected.value == reading.value,
                  selected.caret == span.location, selected.selectionLength == span.length else { return false }
            return Self.selectedText(of: element).map { DraftSpan.matches($0.utf16, span.text.utf16) } ?? true
        }
        guard await inserter.paste(written, stillSelected: stillSelected) else {
            await restoreIfStillSelected()
            keptReason = "the paste failed"
            return false
        }
        let deadline = Date().addingTimeInterval(Self.landingWait)
        while Date() < deadline {
            if let now = PasteCheck.reading(of: element), now.value != reading.value,
               let result = await swapped(now) { return result }
            try? await Task.sleep(for: .milliseconds(50))
        }
        await restoreIfStillSelected()
        if PasteCheck.reading(of: element)?.value == reading.value { refusedByApp() }
        Log.insertion.info("draft: the paste over it never showed — kept as it was")
        keptReason = "the field never showed the written text"
        return false
    }

    /// The field's own answer for what is selected: an Electron field can
    /// select a line break past the range it was asked for. Nil from a
    /// field that doesn't say, where the range read-back stands alone.
    private static func selectedText(of element: AXUIElement) -> String? {
        var out: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &out) == .success else {
            return nil
        }
        return out as? String
    }

    /// No key pressed for `typingPause`, waited for up to `typingWait`.
    /// Hardware keys only: VoiceiQ's own ⌘V doesn't count.
    private static func typingPaused() async -> Bool {
        let deadline = Date().addingTimeInterval(typingWait)
        while CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown) < typingPause {
            guard !Task.isCancelled, Date() < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return true
    }

    static let typingPause: TimeInterval = 0.4
    static let typingWait: TimeInterval = 2

    /// The text this dictation left in the field: the written text after a
    /// swap, else the draft.
    public var text: String? { landed }

    public func highlightReplacement() -> Bool {
        guard let location = replacementLocation, let landed, !landed.isEmpty,
              Self.focusedTarget(context: context).map({ CFEqual($0, element) }) == true,
              let reading = PasteCheck.reading(of: element),
              DraftSpan(location: location, text: landed).isIntact(in: reading.value) else { return false }
        let lines = visibleLines(location: location, text: landed)
        guard !lines.isEmpty else { return false }
        marks.highlight(lines)
        return true
    }

    public func stopShowing() {
        stopped = true
    }

    public func end() {
        ended = true
        tracking?.cancel()
        marks.clear()
        field?.forget(id)
    }

    // MARK: - Field geometry

    /// The underline follows the draft as the user types around it, and
    /// goes when the draft can no longer be found.
    private func follow() {
        guard !ended, let field, !field.isBusy else { return }
        // Another app or field in front: no marks over it.
        guard Self.focusedTarget(context: context).map({ CFEqual($0, element) }) == true else {
            return marks.underline([])
        }
        _ = field.sync()
        drawUnderline()
    }

    private func drawUnderline() {
        guard let span = field?.ledger.draft(id) else { return marks.underline([]) }
        marks.underline(visibleLines(location: span.location, text: span.text))
    }

    private func visibleLines(location: Int, text: String) -> [CGRect] {
        guard let clip = Self.visibleFrame(of: element) else { return [] }
        return Self.lineRects(in: element, location: location, text: text)
            .compactMap { Self.clipped($0, to: clip) }
    }

    /// Sets the selection and reads it back. With `holding`, the field must
    /// also still read exactly that text: a key typed between the read and
    /// the selection would shift what the range covers.
    /// Chromium applies the selection in its renderer and answers from its
    /// tree afterwards, so the read-back is polled for up to 200 ms.
    private func select(_ location: Int, _ length: Int, holding value: String? = nil) async -> Bool {
        var range = CFRange(location: location, length: length)
        guard let rangeValue = AXValueCreate(.cfRange, &range),
              AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, rangeValue) == .success
        else { return false }
        return await Self.waitForSelection(location, length, holding: value, read: { PasteCheck.reading(of: element) })
    }

    static func waitForSelection(_ location: Int, _ length: Int, holding value: String?,
                                 read: () -> PasteCheck.Reading?, confirmed: () -> Bool = { true }) async -> Bool {
        for attempt in 0..<6 {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(40)) }
            guard let now = read() else { return false }
            if let value, now.value != value { return false }
            if now.caret == location, now.selectionLength == length, confirmed() { return true }
        }
        return false
    }

    /// Both the app and the system must still point to the field at Stop.
    static func focusedTarget(context: DictationContext) -> AXUIElement? {
        guard let pid = context.targetPID, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else {
            return nil
        }
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.25)
        if let stop = context.focusedField?.stoppedIn {
            guard sameFocus(stop.element, app: element, system: AXInserter.focusedElement(targetPID: pid)) else { return nil }
        } else if let start = context.focusedField?.element, !CFEqual(start as CFTypeRef, element) { return nil }
        return element
    }

    private static func slice(_ value: String, _ location: Int, _ length: Int) -> String {
        let units = Array(value.utf16)
        guard location >= 0, length > 0, location + length <= units.count else { return "" }
        // Never half an emoji at the end.
        let end = UTF16.isLeadSurrogate(units[location + length - 1]) ? location + length - 1 : location + length
        return String(decoding: units[location..<end], as: UTF16.self)
    }

    /// The field refused a swap for a reason that isn't the user's: its
    /// place gets no more drafts (`MacDraftPlaces`), so the cost is one
    /// dictation kept as heard.
    private func refusedByApp() {
        if failureIsTheField { MacDraftPlaces.shared.refused(place) }
    }

    /// Whether a failure just now says something about the field: the
    /// dictation wasn't cancelled or ended meanwhile, and its field is still
    /// the focused one. A learned place lasts 30 days, so an Esc or a click
    /// elsewhere during a paste must not teach it.
    /// A key or click since the insert or the swap began may be what
    /// changed the field or moved its selection.
    private var failureIsTheField: Bool {
        !ended && !stopped && !PasteCheck.userActed(since: attemptStartedAt)
            && Self.focusedTarget(context: context).map { CFEqual($0, element) } == true
    }

    /// When the draft's insert, or its swap after the typing pause, began.
    private var attemptStartedAt = Date()

    static func isChromiumOrElectron(bundleID: String?, bundleURL: URL?) -> Bool {
        bundleID.map(AppQuirks.needsManualAccessibility.contains) == true
            || AccessibilityWaker.isElectron(bundleURL)
            || bundleURL.map { !TypingInserter.chromiumMajorVersions(in: $0).isEmpty } == true
    }

    /// The cursor's rect, from the character before it when that is on
    /// the same line: an empty range at the end of an NSTextView reports
    /// the line below.
    static func caretRect(in element: AXUIElement, at caret: Int, of value: String) -> CGRect? {
        let utf16 = value.utf16
        // The whole character before the caret: an emoji is two UTF-16 units.
        if caret > 0, caret <= utf16.count,
           let end = utf16.index(utf16.startIndex, offsetBy: caret).samePosition(in: value),
           let previous = value[..<end].last, !previous.isNewline,
           let rect = bounds(in: element, location: caret - previous.utf16.count, length: previous.utf16.count),
           rect.height > 1 {
            return CGRect(x: rect.maxX, y: rect.minY, width: 0, height: rect.height)
        }
        if let rect = bounds(in: element, location: caret, length: 0), rect.height > 1 {
            return CGRect(x: rect.minX, y: rect.minY, width: 0, height: rect.height)
        }
        return nil
    }

    /// The part of the screen where the field shows text, in AppKit
    /// coordinates: its own frame, cut to every scroll area, web area and
    /// window it sits in. Text scrolled out of a single-line field or out of
    /// a scroll view lies outside it.
    static func visibleFrame(of element: AXUIElement) -> CGRect? {
        guard var visible = frame(of: element) else { return nil }
        var current = element
        for _ in 0..<40 {
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = unsafeDowncast(parent as AnyObject, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(current, 0.25)
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role) == .success,
                  let role = role as? String else { continue }
            if ["AXScrollArea", "AXWebArea", "AXWindow"].contains(role), let outer = frame(of: current) {
                visible = visible.intersection(outer)
            }
            if role == "AXWindow" { break }
        }
        return visible.isNull || visible.width < 1 || visible.height < 1 ? nil : visible
    }

    /// An element's AXPosition and AXSize, flipped to AppKit coordinates.
    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionRef: CFTypeRef?, sizeRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionRef) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeRef) == .success,
              let positionRef, let sizeRef,
              CFGetTypeID(positionRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(positionRef as! AXValue, .cgPoint, &position),
              AXValueGetValue(sizeRef as! AXValue, .cgSize, &size) else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: position.x, y: primaryHeight - position.y - size.height, width: size.width, height: size.height)
    }

    /// The visible part of one underlined line: nil when its line is
    /// outside the field, or only a sliver of it shows.
    static func clipped(_ line: CGRect, to visible: CGRect) -> CGRect? {
        guard line.midY >= visible.minY, line.midY <= visible.maxY else { return nil }
        let minX = max(line.minX, visible.minX), maxX = min(line.maxX, visible.maxX)
        guard maxX - minX >= 4 else { return nil }
        return CGRect(x: minX, y: line.minY, width: maxX - minX, height: line.height)
    }

    /// Where the spinner goes for a caret: on its line, kept inside the
    /// field; nil when the caret's line is not in view.
    static func spinnerSpot(for caret: CGRect, in visible: CGRect) -> CGRect? {
        guard caret.midY >= visible.minY, caret.midY <= visible.maxY else { return nil }
        // The spinner is drawn from 3 pt right of this x (`DraftOverlay`).
        let room = DraftOverlaySize.spinner + 5
        let x = min(max(caret.minX, visible.minX), visible.maxX - room)
        guard x >= visible.minX else { return nil }
        return CGRect(x: x, y: caret.minY, width: 0, height: caret.height)
    }

    /// Monaco's hidden input: a textarea of class `inputarea`, or the
    /// `native-edit-context` div that replaces it in newer Monaco.
    static func isMonaco(_ element: AXUIElement) -> Bool {
        var classes: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXDOMClassList" as CFString, &classes) == .success,
              let list = classes as? [String] else { return false }
        return list.contains("inputarea") || list.contains("native-edit-context")
    }

    /// WebKit and Chromium page fields report a selected-text write as
    /// done and ignore it, so they are written by ⌘V.
    nonisolated static func isInWebArea(_ element: AXUIElement) -> Bool {
        webAreaMembership(element) == true
    }

    /// A missing parent does not establish whether browser offsets apply.
    nonisolated static func webAreaMembership(_ element: AXUIElement) -> Bool? {
        var current = element
        for _ in 0..<80 {
            AXUIElementSetMessagingTimeout(current, 0.25)
            var role: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXRoleAttribute as CFString, &role) == .success,
                  let name = role as? String else { return nil }
            if name == "AXWebArea" { return true }
            if name == "AXWindow" || name == "AXApplication" { return false }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return nil }
            current = unsafeDowncast(parent as AnyObject, to: AXUIElement.self)
        }
        return nil
    }

    /// One rect per line the range covers, from the field's line ranges;
    /// a single rect when the field has no line attributes and the range
    /// fits on one line; none otherwise.
    static func lineRects(in element: AXUIElement, location: Int, text: String) -> [CGRect] {
        // A fitted leading space can wrap with zero width. Asking for one
        // UTF-16 unit can also split an emoji. Measure a whole visible glyph.
        let leading = text.prefix(while: \.isWhitespace)
        guard let glyph = text[leading.endIndex...].first,
              let oneLine = bounds(in: element, location: location + leading.utf16.count, length: glyph.utf16.count)
        else { return [] }
        let length = text.utf16.count
        let field = frame(of: element)
        let end = location + length
        if let first = line(in: element, at: location), let last = line(in: element, at: end - 1), last >= first {
            var rects: [CGRect] = []
            for number in first...min(last, first + maxLines - 1) {
                guard let lineRange = range(in: element, line: number) else { continue }
                let start = max(location, lineRange.location), stop = min(end, lineRange.location + lineRange.length)
                guard stop > start, let rect = bounds(in: element, location: start, length: stop - start) else { continue }
                rects.append(rect)
            }
            if !rects.isEmpty { return onText(rects, character: oneLine, field: field) }
        }
        guard let whole = bounds(in: element, location: location, length: length) else { return [] }
        return onText([whole], character: oneLine, field: field)
    }

    /// The rects when every one of them lies on a line of text, else none:
    /// an underline is never drawn off the text. Chromium and Electron
    /// fields (VS Code's search box) can answer a range with the whole
    /// field's frame, whose bottom is the field's border, and the draft
    /// then keeps only its spinner and the swap. `character` is the draft's
    /// first character, the measure of one line.
    static let tallestLine: CGFloat = 48

    static func onText(_ rects: [CGRect], character: CGRect, field: CGRect?) -> [CGRect] {
        func isField(_ rect: CGRect) -> Bool {
            guard let field else { return false }
            return abs(rect.minX - field.minX) <= 2 && abs(rect.minY - field.minY) <= 2
                && abs(rect.width - field.width) <= 2 && abs(rect.height - field.height) <= 2
        }
        // No dictated line of text is taller than `tallestLine`: a taller
        // character is a box around more than one line.
        guard character.width >= 1, character.height <= tallestLine, !isField(character) else { return [] }
        // A line with no width (only a space where it wraps) has nothing to mark.
        let lines = rects.filter { $0.width >= 1 }
        // One line taller than a line, or the field itself, and the field's
        // other answers can't be trusted either.
        guard lines.allSatisfy({ $0.height <= character.height * 1.6 && !isField($0) }) else { return [] }
        return lines
    }

    /// `kAXBoundsForRangeParameterizedAttribute`, flipped from the top-left
    /// screen origin Accessibility uses to AppKit's bottom-left one.
    static func bounds(in element: AXUIElement, location: Int, length: Int) -> CGRect? {
        var range = CFRange(location: location, length: length)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         parameter, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(out as! AXValue, .cgRect, &rect), rect.height > 0 else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func line(in element: AXUIElement, at index: Int) -> Int? {
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXLineForIndexParameterizedAttribute as CFString,
                                                         index as CFNumber, &out) == .success else { return nil }
        return out as? Int
    }

    private static func range(in element: AXUIElement, line: Int) -> CFRange? {
        var out: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXRangeForLineParameterizedAttribute as CFString,
                                                         line as CFNumber, &out) == .success,
              let out, CFGetTypeID(out) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(out as! AXValue, .cfRange, &range) else { return nil }
        return range
    }
}
/// One field's drafts, shared by the dictations that have one in it, and
/// a turn for writing to it: one dictation's selection must never take
/// another's paste.
@MainActor
final class DraftField {
    let element: AXUIElement
    var ledger: DraftLedger
    private var locked = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private static var fields: [DraftField] = []

    private init(element: AXUIElement, value: String) {
        self.element = element
        self.ledger = DraftLedger(value: value)
    }

    /// The field's ledger, made when its first draft starts.
    static func open(_ element: AXUIElement) -> DraftField {
        if let field = fields.first(where: { CFEqual($0.element, element) }) { return field }
        let field = DraftField(element: element, value: PasteCheck.reading(of: element)?.value ?? "")
        fields.append(field)
        return field
    }

    /// Reads the field and follows the drafts through what changed.
    func sync() -> PasteCheck.Reading? {
        guard let reading = PasteCheck.reading(of: element) else { return nil }
        ledger.observe(reading.value)
        return reading
    }

    var isBusy: Bool { locked }

    func acquire() async {
        guard locked else { locked = true; return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func release() {
        guard waiters.isEmpty else { return waiters.removeFirst().resume() }
        locked = false
        // A dictation that ended while another held the field.
        if ledger.drafts.isEmpty { Self.fields.removeAll { $0 === self } }
    }

    /// A dictation is done with its draft; a field with none left is closed.
    func forget(_ id: UUID) {
        ledger.remove(id)
        if ledger.drafts.isEmpty, !locked { Self.fields.removeAll { $0 === self } }
    }
}
#endif
