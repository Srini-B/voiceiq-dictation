#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// A password field, told by the focused element itself: it, or one of its
/// nearest ancestors, has the role or subrole `AXSecureTextField` (a native
/// `NSSecureTextField`, a web page's `<input type=password>`).
///
/// Not by `IsSecureEventInputEnabled()` alone: that flag is system-wide, and
/// any app can leave it on while the user types somewhere else entirely
/// (Terminal's Secure Keyboard Entry, a password manager, a stuck
/// loginwindow). Gating on it refused dictation in ordinary fields (cyron,
/// 0.9.0). Secure input only hides keystrokes from event taps; reading the
/// focused element, the Accessibility write and a posted ⌘V all still work
/// under it. The flag still counts when the focused field can't be told: with
/// secure input on, a focus that can't be read or is only a window or app (a
/// Chromium app before its tree is built), the system's own password sheet,
/// and a password manager in front are all taken as a password field.
public enum PasswordField {
    public static var isFocused: Bool {
        let front = NSWorkspace.shared.frontmostApplication
        if let id = front?.bundleIdentifier, apps.contains(id) { return true }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        var role = ""
        if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
            let element = unsafeDowncast(focused as AnyObject, to: AXUIElement.self)
            if contains(element) { return true }
            role = string(kAXRoleAttribute, of: element) ?? ""
        }
        guard unreadableRoles.contains(role), IsSecureEventInputEnabled() else { return false }
        // A Chromium app may not have built its tree yet: the next try can tell.
        AccessibilityWaker.wakeIfNeeded(bundleID: front?.bundleIdentifier, pid: front?.processIdentifier)
        return true
    }

    /// Whether `element` or one of its four nearest ancestors is a password
    /// field: a web view may report focus on an element inside the field.
    public static func contains(_ element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0..<5 {
            guard let element = current else { return false }
            AXUIElementSetMessagingTimeout(element, 0.25)
            let role = string(kAXRoleAttribute, of: element)
            if matches(role: role, subrole: string(kAXSubroleAttribute, of: element)) { return true }
            if role == "AXWindow" || role == "AXWebArea" || role == "AXApplication" { return false }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID() else { return false }
            current = unsafeDowncast(parent as AnyObject, to: AXUIElement.self)
        }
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

    private static let unreadableRoles: Set<String> = ["AXWindow", "AXApplication", ""]

    private static func string(_ attribute: String, of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }
}
#endif
