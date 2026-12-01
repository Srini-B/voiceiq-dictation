import AppKit; import ApplicationServices
func attr(_ e: AXUIElement, _ a: String) -> AnyObject? { var v: AnyObject?; return AXUIElementCopyAttributeValue(e, a as CFString, &v) == .success ? v : nil }
let app = AXUIElementCreateApplication(NSRunningApplication.runningApplications(withBundleIdentifier: "io.blue.voiceiq").first!.processIdentifier)
for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement]) ?? [] where ((attr(w, kAXTitleAttribute) as? String) ?? "") == CommandLine.arguments[1] {
  if let b = attr(w, kAXCloseButtonAttribute) { AXUIElementPerformAction(b as! AXUIElement, kAXPressAction as CFString); print("closed") }
}
