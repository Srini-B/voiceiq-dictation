import AppKit; import CoreGraphics
let f = DateFormatter(); f.dateFormat = "HH:mm:ss.SSS"
var last = ""
let end = Date().addingTimeInterval(Double(CommandLine.arguments[1])!)
while Date() < end {
  let front = NSWorkspace.shared.frontmostApplication
  let pid = front?.processIdentifier ?? 0
  let ws = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
  let w = ws.first { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }
  let s = "\(front?.bundleIdentifier ?? "-") id=\(w?[kCGWindowNumber as String] ?? "-") name=\(w?[kCGWindowName as String] as? String ?? "<nil>")"
  if s != last { print(f.string(from: Date()), s); fflush(stdout); last = s }
  usleep(50_000)
}
