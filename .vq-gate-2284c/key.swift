import CoreGraphics; import Foundation
let a = CommandLine.arguments; let code = CGKeyCode(Int(a[1])!)
var f: CGEventFlags = []
for m in a.dropFirst(2) { switch m { case "cmd": f.insert(.maskCommand); case "shift": f.insert(.maskShift); case "ctrl": f.insert(.maskControl); case "alt": f.insert(.maskAlternate); default: break } }
let s = CGEventSource(stateID: .hidSystemState)
let d = CGEvent(keyboardEventSource: s, virtualKey: code, keyDown: true)!; d.flags = f; d.post(tap: .cghidEventTap)
usleep(30000)
let u = CGEvent(keyboardEventSource: s, virtualKey: code, keyDown: false)!; u.flags = f; u.post(tap: .cghidEventTap)
