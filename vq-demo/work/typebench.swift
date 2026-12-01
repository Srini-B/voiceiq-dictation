import AppKit
import ApplicationServices
import Carbon.HIToolbox

// typebench <bundle id> <text file> <out file>
// Activates the app, posts the text as keyboardSetUnicodeString events of at
// most 20 UTF-16 units each (TypingInserter's burst mode: key code 0, no gap),
// then reads the focused element's AXValue until it stops changing.
let args = CommandLine.arguments
let bundleID = args[1]
let text = try! String(contentsOfFile: args[2], encoding: .utf8)
let outPath = args[3]
var report: [String: Any] = ["target": bundleID, "chars": text.count, "utf16": text.utf16.count]

func focusedValue(_ pid: pid_t) -> String? {
    let app = AXUIElementCreateApplication(pid)
    var el: CFTypeRef?
    guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &el) == .success, let el else { return nil }
    var v: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el as! AXUIElement, kAXValueAttribute as CFString, &v) == .success else { return nil }
    return v as? String
}

guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else {
    try! "no app".write(toFile: outPath, atomically: true, encoding: .utf8); exit(1)
}
app.activate()
// Chromium exposes web content to AX only once asked.
AXUIElementSetAttributeValue(AXUIElementCreateApplication(app.processIdentifier), "AXManualAccessibility" as CFString, kCFBooleanTrue)
Thread.sleep(forTimeInterval: 3.0)
let before = focusedValue(app.processIdentifier) ?? "<unreadable>"
report["before_len"] = before.count

let source = CGEventSource(stateID: .privateState)!
var chunks: [[UniChar]] = []
var current: [UniChar] = []
for ch in text {
    let u = Array(String(ch).utf16)
    if current.count + u.count > 20 { chunks.append(current); current = [] }
    current += u
}
if !current.isEmpty { chunks.append(current) }
report["events"] = chunks.count * 2

let t0 = Date()
for units in chunks {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)!
        units.withUnsafeBufferPointer { e.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
        e.flags = []
        e.post(tap: .cghidEventTap)
    }
}
report["post_ms"] = Int(Date().timeIntervalSince(t0) * 1000)

// Settle: the value stops changing for 1 s (10 s at most).
var last = focusedValue(app.processIdentifier) ?? ""
var lastChange = Date()
while Date().timeIntervalSince(lastChange) < 1.0 && Date().timeIntervalSince(t0) < 10 {
    Thread.sleep(forTimeInterval: 0.02)
    let now = focusedValue(app.processIdentifier) ?? ""
    if now != last { last = now; lastChange = Date() }
}
report["settled_ms"] = Int(lastChange.timeIntervalSince(t0) * 1000)
let added = last.hasPrefix(before) ? String(last.dropFirst(before.count)) : last
report["after_len"] = last.count
report["exact"] = added == text
if added != text {
    // first difference, for the report
    let a = Array(added), b = Array(text)
    var i = 0
    while i < min(a.count, b.count) && a[i] == b[i] { i += 1 }
    report["first_diff_at"] = i
    report["expected_around"] = String(b[max(0, i - 10)..<min(b.count, i + 20)])
    report["got_around"] = String(a[max(0, i - 10)..<min(a.count, i + 20)])
}
// Cross-check through the clipboard: ⌘A, ⌘C in the field.
func key(_ code: Int, _ flags: CGEventFlags) {
    for down in [true, false] {
        let e = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down)!
        e.flags = flags; e.post(tap: .cghidEventTap)
    }
}
NSPasteboard.general.clearContents()
key(kVK_ANSI_A, .maskCommand); Thread.sleep(forTimeInterval: 0.3)
key(kVK_ANSI_C, .maskCommand); Thread.sleep(forTimeInterval: 0.5)
key(kVK_RightArrow, []); Thread.sleep(forTimeInterval: 0.2)
let copied = NSPasteboard.general.string(forType: .string) ?? ""
report["clipboard_len"] = copied.count
report["clipboard_exact"] = copied == text || copied.hasSuffix(text)
if !(copied == text || copied.hasSuffix(text)) {
    let a = Array(copied), b = Array(text)
    var i = 0
    while i < min(a.count, b.count) && a[i] == b[i] { i += 1 }
    report["clipboard_first_diff_at"] = i
    report["clipboard_got_around"] = String(a[max(0, i - 10)..<min(a.count, i + 20)])
}
let data = try! JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
try! data.write(to: URL(fileURLWithPath: outPath))
