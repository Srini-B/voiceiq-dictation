// Latency and live multi-window harness for VoiceiQ in TextEdit.
//   vqh run <out.jsonl> <wav>...            [N0=k] timed dictations into the TextEdit window in front
//   vqh live <tab|window|late> <out.jsonl> <wav>   one scripted multi-window dictation
//   vqh menu                                 prints VoiceiQ's status menu
//   vqh quit                                 presses "Quit VoiceiQ"
//   vqh wins <bundleID>                      prints the app's windows (and Safari tabs)
//   vqh raise <bundleID> <title-substring>   brings that window to the front
import AppKit
import ApplicationServices
import AVFoundation
import Foundation

func now() -> Double { Double(clock_gettime_nsec_np(CLOCK_UPTIME_RAW)) / 1e9 }
func fail(_ s: String) -> Never { FileHandle.standardError.write((s + "\n").data(using: .utf8)!); exit(1) }
func attr(_ el: AXUIElement, _ a: String) -> AnyObject? {
    var v: AnyObject?
    return AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success ? v : nil
}
func children(_ el: AXUIElement) -> [AXUIElement] { (attr(el, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func title(_ el: AXUIElement) -> String { (attr(el, kAXTitleAttribute) as? String) ?? "" }
func role(_ el: AXUIElement) -> String { (attr(el, kAXRoleAttribute) as? String) ?? "" }
let wallFormat: DateFormatter = { let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"; return f }()
func wall() -> String { wallFormat.string(from: Date()) }

guard AXIsProcessTrusted() else { fail("not trusted for Accessibility") }
let args = CommandLine.arguments
guard args.count >= 2 else { fail("usage: see header") }

func running(_ id: String) -> NSRunningApplication? { NSRunningApplication.runningApplications(withBundleIdentifier: id).first }
func appElement(_ id: String) -> AXUIElement {
    guard let a = running(id) else { fail("\(id) not running") }
    return AXUIElementCreateApplication(a.processIdentifier)
}
func windows(_ app: AXUIElement) -> [AXUIElement] { (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] }
func isFront(_ app: AXUIElement) -> Bool { (attr(app, kAXFrontmostAttribute) as? Bool) ?? false }
func openApp(_ name: String) {
    let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/open"); p.arguments = ["-a", name]
    try? p.run(); p.waitUntilExit()
}
func raise(_ app: AXUIElement, _ win: AXUIElement, appName: String) -> Bool {
    if !isFront(app) { openApp(appName) }
    AXUIElementPerformAction(win, kAXRaiseAction as CFString)
    AXUIElementSetAttributeValue(win, kAXMainAttribute as CFString, kCFBooleanTrue)
    usleep(150_000)
    guard isFront(app), let fw = attr(app, kAXFocusedWindowAttribute) else { return false }
    return CFEqual(fw, win)
}
let src = CGEventSource(stateID: .hidSystemState)
func key(_ code: CGKeyCode, _ flags: CGEventFlags) {
    let d = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: true)!; d.flags = flags; d.post(tap: .cghidEventTap)
    usleep(30_000)
    let u = CGEvent(keyboardEventSource: src, virtualKey: code, keyDown: false)!; u.flags = flags; u.post(tap: .cghidEventTap)
}
func pressFn() {
    let down = CGEvent(keyboardEventSource: src, virtualKey: 63, keyDown: true)!
    down.type = .flagsChanged; down.flags = .maskSecondaryFn; down.post(tap: .cghidEventTap)
    usleep(60_000)
    let up = CGEvent(keyboardEventSource: src, virtualKey: 63, keyDown: false)!
    up.type = .flagsChanged; up.flags = []; up.post(tap: .cghidEventTap)
}
func duration(_ path: String) -> Double {
    guard let f = try? AVAudioFile(forReading: URL(fileURLWithPath: path)) else { fail("bad wav \(path)") }
    return Double(f.length) / f.fileFormat.sampleRate
}
func textArea(in win: AXUIElement) -> AXUIElement? {
    var queue = [win]
    while !queue.isEmpty {
        let el = queue.removeFirst()
        if role(el) == "AXTextArea" { return el }
        queue += children(el)
    }
    return nil
}
func value(_ el: AXUIElement) -> String { (attr(el, kAXValueAttribute) as? String) ?? "" }
func appendWriter(_ path: String) -> FileHandle {
    if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
    let h = FileHandle(forWritingAtPath: path)!; h.seekToEndOfFile(); return h
}

/// Puts "\n[n] " at the end of the target document, with the caret after it.
func prepare(_ ta: AXUIElement, _ n: Int) -> String {
    let before = value(ta)
    let lead = before.isEmpty || before.hasSuffix("\n") ? "" : "\n"
    let base = before + lead + "[\(n)] "
    AXUIElementSetAttributeValue(ta, kAXValueAttribute as CFString, base as CFString)
    var r = CFRange(location: (base as NSString).length, length: 0)
    AXUIElementSetAttributeValue(ta, kAXSelectedTextRangeAttribute as CFString, AXValueCreate(.cfRange, &r)!)
    usleep(800_000)
    return value(ta)
}

/// Polls the target text area every 15 ms from key-up until its value has been
/// stable for 2 s after the first change (or 40 s pass).
func waitText(_ ta: AXUIElement, baseline: String, tKeyUp: Double, te: AXUIElement) -> [String: Any] {
    var last = baseline, lastChange = 0.0, draftT: Double?
    var states: [[String: Any]] = []
    var focusLost = false, timedOut = false
    while true {
        usleep(15_000)
        let t = now() - tKeyUp
        if !isFront(te) { focusLost = true }
        let v = value(ta)
        if v != last {
            last = v; lastChange = t
            states.append(["t_ms": Int(t * 1000), "v": v])
            if draftT == nil { draftT = t }
        }
        if draftT != nil, t - lastChange >= 6.0 { break }
        if t > 40 { timedOut = true; break }
    }
    func strip(_ s: String) -> String { s.hasPrefix(baseline) ? String(s.dropFirst(baseline.count)) : "<<baseline changed>> " + s }
    return [
        "draft_ms": draftT.map { Int($0 * 1000) } ?? -1,
        "final_ms": draftT == nil ? -1 : Int(lastChange * 1000),
        "final": strip(last), "baseline_kept": last.hasPrefix(baseline), "changes": states.count,
        "states": states.map { ["t_ms": $0["t_ms"]!, "v": strip($0["v"] as! String)] },
        "focus_lost_after_keyup": focusLost, "timed_out": timedOut,
    ]
}

let teID = "com.apple.TextEdit"
switch args[1] {
case "run":
    guard args.count >= 4 else { fail("usage: vqh run out.jsonl wav...") }
    let out = appendWriter(args[2])
    let n0 = Int(ProcessInfo.processInfo.environment["N0"] ?? "0")!
    let te = appElement(teID)
    guard let w = attr(te, kAXFocusedWindowAttribute) else { fail("no TextEdit window") }
    let doc = w as! AXUIElement
    guard let ta = textArea(in: doc) else { fail("no text area") }
    if ProcessInfo.processInfo.environment["CLEAR"] != nil { _ = raise(te, doc, appName: "TextEdit"); AXUIElementSetAttributeValue(ta, kAXValueAttribute as CFString, "" as CFString) }
    for (i, wav) in args[3...].enumerated() {
        let n = n0 + i + 1
        guard raise(te, doc, appName: "TextEdit") else { fail("cannot bring the TextEdit window front for #\(n)") }
        let baseline = prepare(ta, n)
        let audio = duration(wav)
        pressFn()
        usleep(UInt32((audio + 0.5) * 1e6))
        let keyUpWall = wall()
        let tKeyUp = now()
        pressFn()
        var rec = waitText(ta, baseline: baseline, tKeyUp: tKeyUp, te: te)
        rec["n"] = n; rec["wav"] = wav; rec["audio_s"] = audio; rec["key_up"] = keyUpWall
        out.write(try! JSONSerialization.data(withJSONObject: rec)); out.write("\n".data(using: .utf8)!)
        print("#\(n) \(keyUpWall) draft \(rec["draft_ms"]!) final \(rec["final_ms"]!) changes \(rec["changes"]!) focusLost \(rec["focus_lost_after_keyup"]!) :: \(rec["final"]!)")
        fflush(stdout)
        sleep(3)
    }
case "live":
    guard args.count == 5 else { fail("usage: vqh live tab|window|late out.jsonl wav") }
    let scenario = args[2], out = appendWriter(args[3]), wav = args[4]
    let n = Int(ProcessInfo.processInfo.environment["N"] ?? "100")!
    let te = appElement(teID)
    let teWins = windows(te)
    guard let doc1 = teWins.first(where: { title($0).hasPrefix("doc1") }) else { fail("no doc1 window") }
    guard let doc2 = teWins.first(where: { title($0).hasPrefix("doc2") }) else { fail("no doc2 window") }
    guard let ta = textArea(in: doc1) else { fail("no doc1 text area") }
    guard raise(te, doc1, appName: "TextEdit") else { fail("cannot bring doc1 front") }
    let baseline = prepare(ta, n)
    let audio = duration(wav)
    var events: [[String: Any]] = []
    func sleepUntil(_ t: Double) { let d = t - now(); if d > 0 { usleep(UInt32(d * 1e6)) } }
    pressFn()
    let t0 = now()
    let startWall = wall()
    let keyUpAt = t0 + audio + 0.5
    func at(_ s: Double, _ what: String, _ body: () -> Bool) {
        sleepUntil(t0 + s)
        let ok = body()
        events.append(["what": what, "at": wall(), "t_s": ((now() - t0) * 1000).rounded() / 1000, "ok": ok])
    }
    switch scenario {
    case "tab":
        let sf = appElement("com.apple.Safari")
        guard let win = windows(sf).first(where: { title($0).contains("Rasmussen") || title($0).contains("ZEP-4410") }) else { fail("no test Safari window") }
        at(3, "Safari front") { raise(sf, win, appName: "Safari") }
        at(5, "Safari next tab (ctrl-tab)") { key(48, .maskControl); usleep(200_000); return title(win).contains("ZEP-4410") }
        at(7, "back to doc1") { raise(te, doc1, appName: "TextEdit") }
    case "window":
        at(3, "doc2 front") { raise(te, doc2, appName: "TextEdit") }
        at(6, "back to doc1") { raise(te, doc1, appName: "TextEdit") }
    case "dense":
        guard let doc3 = teWins.first(where: { title($0).hasPrefix("doc3") }) else { fail("no doc3 window") }
        let d3 = textArea(in: doc3).map(value) ?? ""
        at(audio + 0.5 - (Double(ProcessInfo.processInfo.environment["LEAD"] ?? "0.6") ?? 0.6), "doc3 front (stays through key-up)") { raise(te, doc3, appName: "TextEdit") }
        sleepUntil(keyUpAt)
        let keyUpWallD = wall(), tKeyUpD = now()
        pressFn()
        var rec = waitText(ta, baseline: baseline, tKeyUp: tKeyUpD, te: te)
        rec["doc3_unchanged"] = (textArea(in: doc3).map(value) ?? "") == d3
        rec["n"] = n; rec["scenario"] = scenario; rec["wav"] = wav; rec["audio_s"] = audio
        rec["start"] = startWall; rec["key_up"] = keyUpWallD; rec["events"] = events
        out.write(try! JSONSerialization.data(withJSONObject: rec)); out.write("\n".data(using: .utf8)!)
        print(String(data: try! JSONSerialization.data(withJSONObject: rec, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
        exit(0)
    case "late":
        at(audio + 0.5 - 1.2, "doc2 front") { raise(te, doc2, appName: "TextEdit") }
        at(audio + 0.5 - 0.4, "back to doc1") { raise(te, doc1, appName: "TextEdit") }
    default: fail("unknown scenario")
    }
    sleepUntil(keyUpAt)
    let keyUpWall = wall()
    let tKeyUp = now()
    pressFn()
    var rec = waitText(ta, baseline: baseline, tKeyUp: tKeyUp, te: te)
    rec["n"] = n; rec["scenario"] = scenario; rec["wav"] = wav; rec["audio_s"] = audio
    rec["start"] = startWall; rec["key_up"] = keyUpWall; rec["events"] = events
    out.write(try! JSONSerialization.data(withJSONObject: rec)); out.write("\n".data(using: .utf8)!)
    print(String(data: try! JSONSerialization.data(withJSONObject: rec, options: [.prettyPrinted, .sortedKeys]), encoding: .utf8)!)
case "menu", "quit":
    let vq = appElement("io.blue.voiceiq")
    guard let bar = attr(vq, "AXExtrasMenuBar") else { fail("no status item") }
    guard let item = children(bar as! AXUIElement).first else { fail("no status item child") }
    AXUIElementPerformAction(item, kAXPressAction as CFString)
    usleep(600_000)
    func walk(_ el: AXUIElement, _ depth: Int, _ visit: (AXUIElement, Int) -> Bool) -> Bool {
        for c in children(el) {
            if visit(c, depth) { return true }
            if depth < 3, walk(c, depth + 1, visit) { return true }
        }
        return false
    }
    if args[1] == "menu" {
        _ = walk(item, 0) { el, d in
            let t = title(el); if !t.isEmpty { print(String(repeating: "  ", count: d) + t) }; return false
        }
        AXUIElementPerformAction(item, kAXCancelAction as CFString)
        key(53, [])
    } else {
        let found = walk(item, 0) { el, _ in
            guard title(el) == "Quit VoiceiQ" else { return false }
            AXUIElementPerformAction(el, kAXPressAction as CFString); return true
        }
        if !found { key(53, []); fail("no Quit VoiceiQ item") }
        print("pressed Quit VoiceiQ")
    }
case "wins":
    let a = appElement(args[2])
    print("frontmost: \(isFront(a))")
    for w in windows(a) {
        var line = "- \(title(w))"
        if let d = attr(w, kAXDocumentAttribute) as? String { line += "  [\(d)]" }
        print(line)
        var queue = children(w)
        while !queue.isEmpty {
            let el = queue.removeFirst()
            if role(el) == "AXTabGroup" { print("    tabs: " + children(el).map(title).filter { !$0.isEmpty }.joined(separator: " | ")) }
            else if role(el) != "AXWebArea" { queue += children(el) }
        }
    }
case "size":
    let a = appElement(args[2])
    guard let w = windows(a).first(where: { title($0).contains(args[3]) }) else { fail("no window") }
    var p = CGPoint(x: Double(args[4])!, y: Double(args[5])!), sz = CGSize(width: Double(args[6])!, height: Double(args[7])!)
    AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &p)!)
    AXUIElementSetAttributeValue(w, kAXSizeAttribute as CFString, AXValueCreate(.cgSize, &sz)!)
    print("ok")
case "raise":
    let a = appElement(args[2])
    guard let w = windows(a).first(where: { title($0).contains(args[3]) }) else { fail("no window with \(args[3])") }
    let name = args[2] == teID ? "TextEdit" : (args[2] == "com.apple.Safari" ? "Safari" : args[2])
    print(raise(a, w, appName: name) ? "front" : "not front")
default: fail("unknown command")
}
