import Foundation

/// What starts and stops a dictation: a bare modifier key (fn, a sided ⌘ ⌥ ⌃)
/// or a modifier-plus-key combination like the other shortcuts, both a tap,
/// never a hold; or the middle mouse button held still (`MiddleMouseHold`).
public enum DictationTrigger: Codable, Equatable, Sendable {
    case modifier(HotkeyKey)
    case combo(KeyShortcut)
    case middleMouse

    public static let `default`: DictationTrigger = .modifier(.fn)

    public var displayName: String {
        switch self {
        case .modifier(let key): return key.displayName
        case .combo(let shortcut): return shortcut.displayString
        case .middleMouse: return "Middle mouse button"
        }
    }

    public func conflicts(with other: DictationTrigger) -> Bool {
        switch (self, other) {
        case let (.combo(a), .combo(b)):
            return a.keyCode == b.keyCode && a.modifiers == b.modifiers
                && (a.side == b.side || a.side == .either || b.side == .either || a.modifiers.isEmpty)
        case let (.modifier(key), .combo(combo)), let (.combo(combo), .modifier(key)):
            // A bare modifier fires before the chord's keyDown would toggle a second time.
            switch key {
            case .fn: return false
            case .leftCommand: return combo.side != .right && combo.modifiers.contains(.command)
            case .rightCommand: return combo.side != .left && combo.modifiers.contains(.command)
            case .leftOption: return combo.side != .right && combo.modifiers.contains(.option)
            case .rightOption: return combo.side != .left && combo.modifiers.contains(.option)
            case .leftControl: return combo.side != .right && combo.modifiers.contains(.control)
            case .rightControl: return combo.side != .left && combo.modifiers.contains(.control)
            }
        default: return self == other
        }
    }
}
