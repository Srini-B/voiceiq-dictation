// Probe: can Chrome's Accessibility tree tell who is speaking on a call page?
// Usage: swift axspeak.swift <chrome-pid> <window-title-substring> [seconds=40] [hz=5]
// Opens the web tree (AXEnhancedUserInterface), walks the call window once,
// then polls every element's AXDOMClassList and AXValue/AXDescription at `hz`
// and reports which elements change, under which tile name, and when. The
// setting is switched back off at the end, also on Ctrl-C.
import AppKit
import ApplicationServices

let args = CommandLine.arguments
guard args.count >= 3, let pid = pid_t(args[1]) else {
    print("usage: axspeak <chrome-pid> <title-substring> [seconds] [hz]"); exit(2)
}
let titlePart = args[2]
let seconds = args.count > 3 ? Double(args[3])! : 40
let hz = args.count > 4 ? Double(args[4])! : 5
let app = AXUIElementCreateApplication(pid)
AXUIElementSetMessagingTimeout(app, 1)
let enhanced = "AXEnhancedUserInterface" as CFString

func value(_ e: AXUIElement, _ key: String) -> CFTypeRef? {
    var out: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, key as CFString, &out) == .success ? out : nil
}
func text(_ e: AXUIElement) -> String {
    for key in [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute] {
        if let s = value(e, key as String) as? String, !s.isEmpty { return s }
    }
    return ""
}
func classes(_ e: AXUIElement) -> String { (value(e, "AXDOMClassList") as? [String])?.joined(separator: " ") ?? "" }

func switchOff() { AXUIElementSetAttributeValue(app, enhanced, kCFBooleanFalse) }
signal(SIGINT) { _ in AXUIElementSetAttributeValue(AXUIElementCreateApplication(pid_t(CommandLine.arguments[1])!), "AXEnhancedUserInterface" as CFString, kCFBooleanFalse); exit(1) }

var before: CFTypeRef?
AXUIElementCopyAttributeValue(app, enhanced, &before)
print("AXEnhancedUserInterface before:", (before as? Bool).map(String.init) ?? "unreadable")
AXUIElementSetAttributeValue(app, enhanced, kCFBooleanTrue)
Thread.sleep(forTimeInterval: 2.5)

guard let windows = value(app, kAXWindowsAttribute as String) as? [AXUIElement],
      let window = windows.first(where: { ((value($0, kAXTitleAttribute as String) as? String) ?? "").contains(titlePart) })
else { print("no window titled *\(titlePart)*"); switchOff(); exit(1) }

struct Node { let element: AXUIElement; let parent: Int?; let depth: Int; let role: String; var text: String; var cls: String }
var nodes: [Node] = []
var stack: [(AXUIElement, Int?, Int)] = [(window, nil, 0)]
let walkStart = Date()
while let (e, parent, depth) = stack.popLast(), nodes.count < 8000 {
    let role = value(e, kAXRoleAttribute as String) as? String ?? ""
    nodes.append(Node(element: e, parent: parent, depth: depth, role: role, text: text(e), cls: classes(e)))
    let me = nodes.count - 1
    if let kids = value(e, kAXChildrenAttribute as String) as? [AXUIElement] {
        stack += kids.reversed().map { ($0, me, depth + 1) }
    }
}
print(String(format: "walked %d elements in %.2f s", nodes.count, Date().timeIntervalSince(walkStart)))
for n in nodes.prefix(600) where !n.text.isEmpty || !n.cls.isEmpty {
    print(String(repeating: " ", count: min(n.depth, 30)) + "\(n.role) \"\(n.text.prefix(50))\" [\(n.cls.prefix(80))]")
}

// The tile a node belongs to: the nearest ancestor whose subtree shows exactly one short text.
var texts = Array(repeating: Set<String>(), count: nodes.count)
for i in nodes.indices.reversed() {
    if !nodes[i].text.isEmpty, nodes[i].text.count <= 40 { texts[i].insert(nodes[i].text) }
    if let p = nodes[i].parent { texts[p].formUnion(texts[i]) }
}
func tile(_ i: Int) -> String {
    var j: Int? = i
    while let k = j {
        if texts[k].count == 1 { return texts[k].first! }
        if texts[k].count > 1 { return "?" }
        j = nodes[k].parent
    }
    return "?"
}

var changes: [Int: [Double]] = [:]
let pollStart = Date()
var polls = 0, slowest = 0.0
while Date().timeIntervalSince(pollStart) < seconds {
    let t = Date().timeIntervalSince(pollStart)
    for i in nodes.indices {
        let c = classes(nodes[i].element), x = text(nodes[i].element)
        if c != nodes[i].cls || x != nodes[i].text {
            changes[i, default: []].append(t)
            nodes[i].cls = c; nodes[i].text = x
        }
    }
    polls += 1
    let took = Date().timeIntervalSince(pollStart) - t
    slowest = max(slowest, took)
    Thread.sleep(forTimeInterval: max(0, 1 / hz - took))
}
switchOff()
print(String(format: "%d polls in %.0f s, slowest poll %.2f s", polls, seconds, slowest))

// Speaking intervals per tile: runs of >=2 changes within 1 s.
for (i, stamps) in changes.sorted(by: { $0.key < $1.key }) where stamps.count >= 3 {
    var runs: [(Double, Double)] = []
    for s in stamps {
        if let last = runs.last, s - last.1 <= 1 { runs[runs.count - 1].1 = s } else { runs.append((s, s)) }
    }
    let shown = runs.filter { $0.1 > $0.0 }.map { String(format: "%.1f-%.1f", $0.0, $0.1) }.joined(separator: " ")
    print("\(tile(i)) | \(nodes[i].role) [\(nodes[i].cls.prefix(40))] changes=\(stamps.count) runs: \(shown)")
}
