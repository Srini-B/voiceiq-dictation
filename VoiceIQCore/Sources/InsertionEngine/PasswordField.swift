#if os(macOS)
import AppKit
import ApplicationServices
import Foundation

/// A password field, told by the focused element itself: it, or one of its
/// nearest ancestors, has the role or subrole `AXSecureTextField` (a native
/// `NSSecureTextField` reports it as its subrole, a web page's
/// `<input type=password>` as either), or it belongs to the system's password
/// sheet or a password manager.
///
/// Not by `IsSecureEventInputEnabled()`: that flag is system-wide, and any
/// app can leave it on while the user types somewhere else entirely
/// (Terminal's Secure Keyboard Entry, a password manager, a stuck
/// loginwindow). Gating on it refused dictation in ordinary fields (cyron,
/// 0.9.0). Secure input only hides keystrokes from event taps; reading the
/// focused element, the Accessibility write and a posted ⌘V all still work
/// under it.
///
/// A focus that can't be read is not a password field. Chrome 156 exposes
/// its page's elements only while AXEnhancedUserInterface is on
/// (AXManualAccessibility answers -25205), so with secure input held
/// elsewhere every field of an unwoken Chrome reads as no focus; refusing
/// those refused cyron's case in Chrome (measured 2026-12-04 on the Mac
/// mini). A password field in such a page goes undetected, and so does a
/// terminal's own `sudo`/ssh prompt, a text area like the rest of the
/// terminal: cyron asked to be let dictate even into password fields.
public enum PasswordField {
    public static var isFocused: Bool {
        if let id = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, apps.contains(id) { return true }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        let found = AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused)
        // The system-wide element's timeout is every element's default: put
        // it back, so a read elsewhere keeps its own.
        AXUIElementSetMessagingTimeout(system, 0)
        guard found == .success, let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else {
            // The app may identify a secure field even when the system
            // cannot. Refuse before the clipboard fallback can expose it.
            guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
                  let control = AXInserter.appFocus(pid: pid) else { return false }
            return contains(control)
        }
        let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(element, 0.25)
        return contains(element)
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

    /// Whether `element` belongs to one of `apps`, or it or one of its
    /// four nearest ancestors is a password field, stopping at the first
    /// window or web area: a web view may report focus on an element inside
    /// the field. An element that doesn't answer ends the walk, so a hung
    /// app costs one timeout. `element` keeps the caller's messaging timeout
    /// (an Accessibility write needs its long one); only the ancestors, which
    /// are this walk's own, get a short one.
    public static func contains(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success,
           let id = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier, apps.contains(id) {
            return true
        }
        var current = element
        for level in 0..<5 {
            guard let role = string(kAXRoleAttribute, of: current) else { return false }
            if role == "AXSecureTextField" { return true }
            if role == "AXWindow" || role == "AXWebArea" || role == "AXApplication" { return false }
            if matches(role: role, subrole: string(kAXSubroleAttribute, of: current)) { return true }
            var parent: CFTypeRef?
            guard level < 4, AXUIElementCopyAttributeValue(current, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            current = unsafeDowncast(parent as AnyObject, to: AXUIElement.self)
            AXUIElementSetMessagingTimeout(current, 0.25)
        }
        return false
    }

    private static func string(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
#endif
