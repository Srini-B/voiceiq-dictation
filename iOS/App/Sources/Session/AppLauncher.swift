import Foundation
import VoiceIQObjC

/// Brings an app to the front by bundle ID, the way the app switcher does: it
/// resumes where it was, with no URL for the app to act on.
///
/// Uses `LSApplicationWorkspace`, which is private API, read through
/// `VQPrivateRuntime`: a missing class or selector, a changed type or a raise
/// returns false and the caller falls back to a URL or the swipe-back screen.
enum AppLauncher {
    static func open(bundleID: String) -> Bool {
        guard let workspaceClass = NSClassFromString("LSApplicationWorkspace"),
              let workspace = VQPrivateRuntime.object("defaultWorkspace", of: workspaceClass as AnyObject) else { return false }
        return VQPrivateRuntime.boolean("openApplicationWithBundleID:", of: workspace, argument: bundleID as NSString)?.boolValue ?? false
    }
}
