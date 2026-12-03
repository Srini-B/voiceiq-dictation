#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// A password field, told by the focused element itself: it, or one of its
/// nearest ancestors, has the role or subrole `AXSecureTextField` (a native
/// `NSSecureTextField` reports it as its subrole, a web page's
/// `<input type=password>` as either), or it belongs to the system's password
/// sheet or a password manager.
///
/// Not by `IsSecureEventInputEnabled()` alone: that flag is system-wide, and
/// any app can leave it on while the user types somewhere else entirely
/// (Terminal's Secure Keyboard Entry, a password manager, a stuck
/// loginwindow). Gating on it refused dictation in ordinary fields (cyron,
/// 0.9.0). Secure input only hides keystrokes from event taps; reading the
/// focused element, the Accessibility write and a posted ⌘V all still work
/// under it. The flag counts only when the focused field can't be told: with
/// secure input on, a focus that can't be read or is only a window or app (a
/// Chromium app before its tree is built) is taken as a password field.
///
/// A terminal's own password prompt (`sudo`, ssh) is a text area like the
/// rest of the terminal and is not told apart: refusing every terminal while
/// secure input is on would refuse the case this type exists for.
public enum PasswordField {
    public static var isFocused: Bool {
        let front = NSWorkspace.shared.frontmostApplication
        if let id = front?.bundleIdentifier, apps.contains(id) { return true }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        var role: String?
        let found = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        // The system-wide element's timeout is every element's default: put
        // it back, so a read elsewhere keeps its own.
        AXUIElementSetMessagingTimeout(system, 0)
        if found == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
            let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(element, 0.25)
            switch check(element) {
            case .password: return true
            case .other(let focusedRole): role = focusedRole
            }
        }
        guard role == nil || role == "AXWindow" || role == "AXApplication", IsSecureEventInputEnabled() else { return false }
        // A Chromium app may not have built its tree yet: the next try can tell.
        AccessibilityWaker.wakeIfNeeded(bundleID: front?.bundleIdentifier, pid: front?.processIdentifier)
        return true
    }

    public static func contains(_ element: AXUIElement) -> Bool {
        if case .password = check(element) { return true }
        return false
    }

    public static func matches(role: String?, subrole: String?) -> Bool {
        role == "AXSecureTextField" || subrole == "AXSecureTextField"
    }

    /// Apps whose every field may hold a password: the system's password and
    /// Touch ID sheets, and password managers.
    public static let apps: Set<String> = [
        "com.apple.SecurityAgent",
        "com.1password.1password", "com.agilebits.onepassword7", "com.apple.Passwords",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
        "org.keepassxc.keepassxc", "in.sinew.Enpass-Desktop", "com.apple.keychainaccess",
    ]

    private enum Verdict {
        case password
        /// Not a password field; the focused element's own role, nil when
        /// it couldn't be read.
        case other(role: String?)
    }

    /// `element`'s owner app, then it and up to four ancestors, stopping at
    /// the first window or web area: a web view may report focus on an
    /// element inside the field. An element that doesn't answer ends the
    /// walk, so a hung app costs one timeout. `element` keeps the caller's
    /// messaging timeout (an Accessibility write needs its long one); only
    /// the ancestors, which are this walk's own, get a short one.
    private static func check(_ element: AXUIElement) -> Verdict {
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success,
           let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, apps.contains(id) {
            return .password
        }
        var current = element
        var focusedRole: String?
        for level in 0..<5 {
            guard let role = string(kAXRoleAttribute, of: current) else { return .other(role: focusedRole) }
            if level == 0 { focusedRole = role }
            if role == "AXSecureTextField" { return .password }
            if role == "AXWindow" || role == "AXWebArea" || role == "AXApplication" { break }
            if matches(role: role, subrole: string(kAXSubroleAttribute, of: current)) { return .password }
            var parent: CFTypeRef?
            guard level < 4, AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { break }
            current = unsafeDowncast(parent as AnyObject, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(current, 0.25)
        }
        return .other(role: focusedRole)
    }

    private static func string(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
#endif
