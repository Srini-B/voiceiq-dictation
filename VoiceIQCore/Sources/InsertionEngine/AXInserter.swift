#if os(macOS)
import AppKit
import ApplicationServices
import Foundation
import VoiceIQBridge

/// Tier 1: direct Accessibility insertion at the cursor — no clipboard involved.
///
/// Verification is mandatory: Electron apps report AX set success without
/// inserting (Electron #36337/#37465). We verify by comparing the element's value
/// before and after. Once a write may have reached the host, never send it twice.
@MainActor
public enum AXInserter {
    public enum Result {
        case landed
        case unconfirmed
        /// AX couldn't do it here — the paste tier is still appropriate.
        case notPossible
        /// Another app owns focus, or a draft would go to another field.
        case focusElsewhere
        /// The original field or selection could not be verified.
        case targetChanged
        /// Focus is on a control that never takes text (a button, a menu, a
        /// slider), so a ⌘V would do nothing and the words would look pasted.
        case notATextField
        /// Focus is on a password field: nothing goes in, nothing is copied.
        case passwordField
    }

    /// Roles that can't take even an explicit Paste last. Terminals and
    /// VMs reporting a window can still accept a manual ⌘V, but that
    /// window cannot identify the field at Stop. The idea is FluidVoice's
    /// (altic-dev/FluidVoice, `DeliveryTargetAssessment`); this list is our own.
    public nonisolated static let rolesWithoutText: Set<String> = [
        "AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton", "AXMenuButton",
        "AXMenu", "AXMenuBar", "AXMenuBarItem", "AXMenuItem", "AXDisclosureTriangle",
        "AXSlider", "AXIncrementor", "AXScrollBar", "AXProgressIndicator", "AXBusyIndicator",
        "AXToolbar", "AXImage", "AXStaticText", "AXColorWell", "AXLevelIndicator",
    ]

    /// A container can remain focused while its actual text input changes.
    /// Only an identified text control can authorize an automatic write.
    nonisolated static func isTextControl(_ role: String?) -> Bool {
        switch role {
        case "AXTextArea", "AXTextField", "AXSearchField", "AXComboBox": true
        default: false
        }
    }

    nonisolated static func role(of element: AXUIElement) -> String? {
        var role: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success else { return nil }
        return role as? String
    }

    /// The target app's focused element when text can be typed into it (its
    /// selected text is settable, the same test the insert below needs), else
    /// nil. Called off the main thread at session start. A Chromium or
    /// Electron app may not have built its accessibility tree yet and answer
    /// nil or a non-text element; that counts as "can't tell", so the insert
    /// compares nothing (Parrot's rule, humanitas-labs/parrot, MIT).
    public nonisolated static func focusedTextField(pid: pid_t) -> AXUIElement? {
        guard let element = appFocus(pid: pid), isTextControl(role(of: element)), !PasswordField.contains(element) else { return nil }
        var settable = DarwinBoolean(false)
        guard AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable) == .success,
              settable.boolValue else { return nil }
        return element
    }

    nonisolated static func appFocus(pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return element
    }

    /// Records the target app's focused text field and the text around its
    /// cursor, for the field guard and the writing model.
    public nonisolated static func captureFocusedField(pid: pid_t, bundleID: String? = nil, into capture: FocusedFieldCapture) {
        let element = focusedTextField(pid: pid)
        capture.set(element, surroundingText: element.flatMap(surroundingText(of:)),
                    windowTitle: focusedWindowTitle(pid: pid))
        capture.setPageURL(BrowserPageURL.capture(pid: pid, bundleID: bundleID))
    }

    /// The focused window's title, for the writing model's context line.
    nonisolated static func focusedWindowTitle(pid: pid_t) -> String? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var windowRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowRef) == .success,
              let windowRef, CFGetTypeID(windowRef) == AXUIElementGetTypeID() else { return nil }
        let window = unsafeDowncast(windowRef as AnyObject, to: AXUIElement.self)
        var titleRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleRef) == .success,
              let title = titleRef as? String else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// A one-shot insert can use the frontmost app's own focused control
    /// when the system has no answer. Never override a conflicting answer,
    /// or use this fallback to select a draft for replacement.
    nonisolated static func focusedElement(targetPID: pid_t?, allowAppLookup: Bool = false) -> AXUIElement? {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.5)
        var focusedRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef)
        let element: AXUIElement
        if result == .success {
            guard let focused = focusedRef, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
            element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
            // Another AX query can reset the system-wide default at any time.
            AXUIElementSetMessagingTimeout(element, 0.25)
        } else {
            var isFocused: CFTypeRef?
            guard allowAppLookup, focusedRef == nil, let targetPID,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == targetPID,
                  let control = appFocus(pid: targetPID),
                  AXUIElementCopyAttributeValue(control, kAXFocusedAttribute as CFString, &isFocused) == .success,
                  isFocused as? Bool == true else { return nil }
            element = control
        }
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, targetPID == nil || targetPID == pid,
              isTextControl(role(of: element)), !PasswordField.contains(element) else { return nil }
        return element
    }

    /// Fit, guard and verify a write against the same control. The PID is
    /// already checked by the lookup; at Stop we also pinned the element.
    static func focusedElement(context: DictationContext, isDraft: Bool) -> AXUIElement? {
        guard let element = focusedElement(targetPID: context.targetPID, allowAppLookup: !isDraft),
              focusRefusal(element, pid: context.targetPID, context: context, isDraft: isDraft) == nil else { return nil }
        return element
    }

    /// What a line break does in `element` (`FieldKind`): a text area is a
    /// document unless its app is a chat, a terminal or a code editor, or
    /// VoiceiQ presses Return after the text there; a text field, search
    /// field or combo box is one line; any other role (a web area, a
    /// group) is unknown, so only the layout's own breaks go in.
    static func fieldKind(of element: AXUIElement, context: DictationContext) -> FieldKind? {
        switch role(of: element) {
        case "AXTextArea":
            return FieldKind.document.inApp(context.targetAppBundleID, page: context.focusedField?.pageURL,
                                            returnSends: ReturnAfterPaste.isWanted(for: context))
        case "AXTextField", "AXSearchField", "AXComboBox": return .singleLine
        default: return nil
        }
    }

    nonisolated static func surroundingText(of element: AXUIElement) -> SurroundingText? {
        var rangeRef: CFTypeRef?
        guard let value = fieldText(of: element),
              AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeRef) == .success,
              let rangeRef, CFGetTypeID(rangeRef) == AXValueGetTypeID() else { return nil }
        var range = CFRange()
        guard AXValueGetValue(rangeRef as! AXValue, .cfRange, &range) else { return nil }
        // Only in web content with a line break, where it was measured; a
        // native app's offsets index its value, and its caret at a line's end
        // is left as it reads.
        if value.utf16.contains(0x0A), FieldDraft.isInWebArea(element) {
            // Chromium's offsets skip the "\n" its value writes for each block
            // break: past a second paragraph, an offset indexes the value too
            // early (#247). The offsets' own text puts it in the value.
            let end = range.location + range.length
            if let string = PasteCheck.string(of: element, upTo: end),
               let first = PasteCheck.valueRange(of: range.location, string: string, value: value),
               let last = PasteCheck.valueRange(of: end, string: string, value: value) {
                let start = range.length == 0 ? first.lowerBound : first.upperBound
                range = CFRange(location: start, length: last.lowerBound - start)
            }
            // A caret on an empty line under text reads in Chromium as the end
            // of the line above ("Hi Priya,\n", caret 9): its text then starts
            // after that line break.
            if PasteCheck.endsALineOfText(PasteCheck.Reading(value: value, caret: range.location,
                                                                selectionLength: range.length)),
               caretStartsEmptyLine(element) {
                range.location += 1
            }
        }
        return SurroundingText(value: value, selectionLocation: range.location, selectionLength: range.length)
    }

    /// Whether the caret is at the start of its line with nothing before it
    /// there, by the caret's own text marker: Chromium's offsets give a
    /// paragraph's end and an empty line below it one number, and its line
    /// and bounds answers are the same for both; the marker's line, from
    /// its start to the caret, is empty only on the new line (measured in
    /// Gmail and a contenteditable in Chrome, 2026-12-02; a textarea's
    /// caret at a line's end reads the line's text).
    nonisolated static func caretStartsEmptyLine(_ element: AXUIElement) -> Bool {
        var selected: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &selected) == .success,
              let selected, CFGetTypeID(selected) == AXTextMarkerRangeGetTypeID() else { return false }
        let caret = AXTextMarkerRangeCopyStartMarker(selected as! AXTextMarkerRange)
        var line: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXLineTextMarkerRangeForTextMarker" as CFString,
                                                         caret, &line) == .success,
              let line, CFGetTypeID(line) == AXTextMarkerRangeGetTypeID() else { return false }
        let lineStart = AXTextMarkerRangeCopyStartMarker(line as! AXTextMarkerRange)
        let toCaret = AXTextMarkerRangeCreate(kCFAllocatorDefault, lineStart, caret)
        var text: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, "AXStringForTextMarkerRange" as CFString,
                                                         toCaret, &text) == .success else { return false }
        return (text as? String)?.isEmpty == true
    }

    static func focusRefusal(_ element: AnyObject, pid: pid_t?, context: DictationContext, isDraft: Bool) -> Result? {
        if let target = context.targetPID, let pid, pid != target { return .focusElsewhere }
        if let stopped = context.focusedField?.stoppedIn {
            guard pid == context.targetPID else { return .targetChanged }
            return CFEqual(stopped.element, element) ? nil : .focusElsewhere
        }
        // An unidentifiable Stop target cannot authorize a write, but it
        // isn't evidence that focus moved. Use the neutral clipboard notice.
        guard context.recordingEndedAt == nil else { return .targetChanged }
        if context.targetPID != nil, pid != nil, !isDraft { return nil }
        if let start = context.focusedField?.element, !CFEqual(start, element) { return .focusElsewhere }
        return nil
    }

    static func insert(_ text: String, context: DictationContext, isDraft: Bool, stillWanted: () -> Bool) async -> Result {
        if let bundleID = context.targetAppBundleID, AppQuirks.forcePaste.contains(bundleID) {
            return .notPossible
        }
        // The Chromium a11y wake now happens at session START (AccessibilityWaker),
        // so it never blocks the user's wait for their words.
        let system = AXUIElementCreateSystemWide()
        // A hung target would park this @MainActor call until the system default
        // messaging timeout (seconds), stalling the pill, the status item and the
        // hotkey intent stream behind it. Bound it — a target that can't answer
        // in 1.5s is demoted to the paste tier instead of freezing the app.
        // Deliberately generous: a premature timeout on the SET below would fall
        // through to ⌘V and DOUBLE-INSERT (audit #9).
        AXUIElementSetMessagingTimeout(system, 1.5)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            return .notPossible
        }
        let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
        // Its own timeout: the write and the read-back below must not take a
        // shorter default another check set meanwhile (a timeout pastes twice).
        AXUIElementSetMessagingTimeout(element, 1.5)
        // Before the focus checks, so a password field that took focus is
        // never answered with a copy.
        if PasswordField.contains(element) { return .passwordField }

        // The system-wide focused element must belong to the app the user was
        // dictating into — not whatever stole focus a frame ago (audit L24).
        var elementPID: pid_t = 0
        let pid = AXUIElementGetPid(element, &elementPID) == .success ? elementPID : nil
        if let refusal = focusRefusal(element, pid: pid, context: context, isDraft: isDraft) {
            Log.insertion.info("AXInserter: could not verify the insertion target")
            return refusal
        }

        let role = Self.role(of: element)
        guard isTextControl(role) else {
            // Paste last may deliberately target an opaque editor. Never
            // use the container itself for a direct AX write or Return.
            if context.recordingEndedAt == nil, !isDraft, !rolesWithoutText.contains(role ?? "") { return .notPossible }
            return .notATextField
        }

        // Web editors can accept AXSelectedText without committing it. Use a
        // single guarded paste from the start, never an AX write plus a paste.
        if FieldDraft.isChromiumOrElectron(bundleID: context.targetAppBundleID,
                                           bundleURL: NSRunningApplication(processIdentifier: elementPID)?.bundleURL)
            || FieldDraft.isInWebArea(element) { return .notPossible }

        // Readable value is the precondition for verification; without it we cannot
        // prove the insert landed, so we fall to paste rather than risk a double.
        guard let before = PasteCheck.reading(of: element) else { return .notPossible }

        var settable = DarwinBoolean(false)
        AXUIElementIsAttributeSettable(element, kAXSelectedTextAttribute as CFString, &settable)
        guard settable.boolValue else { return .notPossible }
        guard stillWanted() else { return .targetChanged }
        let write = AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFTypeRef)
        guard write == .success || write == .cannotComplete else { return .notPossible }

        func confirmed() -> Bool {
            PasteCheck.verdict(before: before, after: PasteCheck.reading(of: element), text: text) == .landed
        }
        var landed = confirmed()
        if !landed {
            // Some apps (web content, async editors) update the AX value a beat
            // late. Never fall through to a second write (audit #9). Poll
            // rather than sleep the full budget: most apps answer on the first
            // step, and only the slow ones pay the rest.
            for _ in 0..<3 {
                try? await Task.sleep(nanoseconds: 40_000_000)
                landed = confirmed()
                if landed { break }
            }
        }
        if !landed {
            Log.insertion.info("AXInserter: write unconfirmed; not sending a second copy")
        }
        return landed ? .landed : .unconfirmed
    }

    public static func focusedField(targetPID: pid_t?, bundleID: String?) -> FieldSnapshot? {
        if let bundleID, AppQuirks.forcePaste.contains(bundleID) { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 1.5)
        var focusedRef: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedRef) == .success,
              let focused = focusedRef, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success,
              targetPID == nil || targetPID == pid,
              !PasswordField.contains(element),
              fieldText(of: element) != nil else { return nil }
        return FieldSnapshot(element: element, pid: pid, bundleID: bundleID)
    }

    /// The field's text for auto-learn. WhatsApp's message box reports no
    /// value at all when it is empty (kAXErrorNoValue) rather than "", which
    /// read as an unreadable field, so a new message was never tracked. A
    /// field with no value that says it holds zero characters reads as "".
    nonisolated static func fieldText(of element: AXUIElement) -> String? {
        var valueRef: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, kAXValueAttribute as CFString, &valueRef)
        if result == .success { return valueRef as? String }
        var countRef: CFTypeRef?
        guard result == .noValue,
              AXUIElementCopyAttributeValue(element, kAXNumberOfCharactersAttribute as CFString, &countRef) == .success,
              (countRef as? Int) == 0 else { return nil }
        return ""
    }

    /// Chromium builds its a11y tree lazily; AXManualAccessibility asks for it
    /// without the VoiceOver-reserved side effects. First set can take a moment on
    /// big apps — the ladder's fallback covers the not-ready case.
}
#endif
