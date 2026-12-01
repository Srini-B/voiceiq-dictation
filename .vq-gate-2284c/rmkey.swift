// Opens VoiceiQ Settings from its status menu and presses "Remove Key…", then "Remove Key".
import AppKit
import ApplicationServices

func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
func kids(_ e: AXUIElement) -> [AXUIElement] { (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func label(_ e: AXUIElement) -> String { (attr(e, kAXTitleAttribute) as? String) ?? (attr(e, kAXDescriptionAttribute) as? String) ?? "" }
func find(_ root: AXUIElement, _ match: (AXUIElement) -> Bool, depth: Int = 40) -> AXUIElement? {
    var q = [(root, 0)]
    while !q.isEmpty {
        let (e, d) = q.removeFirst()
        if match(e) { return e }
        if d < depth { q += kids(e).map { ($0, d + 1) } }
    }
    return nil
}
let pid = NSRunningApplication.runningApplications(withBundleIdentifier: "io.blue.voiceiq").first!.processIdentifier
let app = AXUIElementCreateApplication(pid)
let mode = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "list"
if mode == "open" {
    let bar = attr(app, "AXExtrasMenuBar") as! AXUIElement
    let item = kids(bar).first!
    AXUIElementPerformAction(item, kAXPressAction as CFString); usleep(600_000)
    guard let s = find(item, { label($0) == "Settings…" }, depth: 3) else { print("no Settings item"); exit(1) }
    AXUIElementPerformAction(s, kAXPressAction as CFString); usleep(1_500_000)
}
let wins = (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? []
print("windows:", wins.map(label))
for w in wins {
    if mode == "list" || mode == "open" {
        var q = [w]; var out: [String] = []
        while !q.isEmpty { let e = q.removeFirst(); let r = (attr(e, kAXRoleAttribute) as? String) ?? ""; if r == "AXButton" || r == "AXRadioButton" || r == "AXTab" { out.append("\(r):\(label(e))") }; q += kids(e) }
        print(out.joined(separator: " | "))
    }
    if mode.hasPrefix("press:") {
        let want = String(mode.dropFirst(6))
        if let b = find(w, { label($0) == want && ((attr($0, kAXRoleAttribute) as? String) ?? "").hasSuffix("Button") }) {
            AXUIElementPerformAction(b, kAXPressAction as CFString); print("pressed \(want)"); exit(0)
        }
    }
}
if mode.hasPrefix("press:") { print("not found"); exit(1) }
