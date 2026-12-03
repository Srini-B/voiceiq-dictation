#if os(macOS)
import ApplicationServices
import Foundation

/// A password field, told by the focused element itself: its role (a native
/// `NSSecureTextField`) or its subrole (a web page's `<input type=password>`)
/// is `AXSecureTextField`.
///
/// Not by `IsSecureEventInputEnabled()`: that flag is system-wide, and any app
/// can leave it on while the user types somewhere else entirely (Terminal's
/// Secure Keyboard Entry, a password manager, a stuck loginwindow). Gating on
/// it refused dictation in ordinary fields (cyron, 0.9.0). Secure input only
/// hides keystrokes from event taps; reading the focused element, the
/// Accessibility write and a posted ⌘V all still work under it.
public enum PasswordField {
    public static var isFocused: Bool {
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.25)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        return contains(unsafeDowncast(focused as AnyObject, to: AXUIElement.self))
    }

    public static func contains(_ element: AXUIElement) -> Bool {
        [kAXRoleAttribute, kAXSubroleAttribute].contains { attribute in
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success
                && value as? String == "AXSecureTextField"
        }
    }
}
#endif
