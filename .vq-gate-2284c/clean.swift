import AppKit; import ApplicationServices
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
let te = AXUIElementCreateApplication(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first!.processIdentifier)
let w = (attr(te, kAXWindowsAttribute) as! [AXUIElement]).first { ((attr($0, kAXTitleAttribute) as? String) ?? "").hasPrefix("doc1") }!
var q = [w]; while !q.isEmpty { let e = q.removeFirst(); if (attr(e, kAXRoleAttribute) as? String) == "AXTextArea" {
  let v = (attr(e, kAXValueAttribute) as? String) ?? ""
  let kept = v.components(separatedBy: "\n").filter { $0.range(of: #"^\[\d+\]\s*$"#, options: .regularExpression) == nil }
  AXUIElementSetAttributeValue(e, kAXValueAttribute as CFString, kept.joined(separator: "\n") as CFString); print("lines", kept.count); break }
  q += (attr(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
