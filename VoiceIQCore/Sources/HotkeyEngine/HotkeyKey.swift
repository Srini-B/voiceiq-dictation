import CoreGraphics
import Foundation

/// A bare-modifier dictation key. These are exactly the keys RegisterEventHotKey and
/// Electron's globalShortcut cannot capture — hence the CGEventTap engine.
public enum HotkeyKey: String, CaseIterable, Codable, Sendable {
    case fn
    case rightCommand
    case rightOption
    case rightControl
    case leftCommand
    case leftOption
    case leftControl

    /// The mic key sends keyDown and keyUp, not flagsChanged. macOS adds
    /// SecondaryFn, which KeyShortcut ignores. Ordinary F5 is code 96.
    public static let microphone = KeyShortcut(keyCode: 176, modifiers: [])

    /// Virtual keycode carried in the flagsChanged event.
    public var keyCode: Int64 {
        switch self {
        case .fn: return 63
        case .rightCommand: return 54
        case .rightOption: return 61
        case .rightControl: return 62
        case .leftCommand: return 55
        case .leftOption: return 58
        case .leftControl: return 59
        }
    }

    /// The key a flagsChanged event's keycode names, so the settings recorder
    /// can capture a press instead of offering a list.
    public init?(keyCode: Int64) {
        guard let key = Self.allCases.first(where: { $0.keyCode == keyCode }) else { return nil }
        self = key
    }

    #if os(macOS)
    /// Whether this key is DOWN per the event's flags. Sided keys use the raw
    /// device-specific bits (NX_DEVICERCMDKEYMASK etc.) — the generic masks stay
    /// set while the opposite-side twin is held, which made us miss releases
    /// (audit L4).
    public func isDown(in flags: CGEventFlags) -> Bool {
        switch self {
        case .fn:
            return flags.contains(.maskSecondaryFn)
        case .rightCommand:
            return flags.rawValue & 0x10 != 0 // NX_DEVICERCMDKEYMASK
        case .rightOption:
            return flags.rawValue & 0x40 != 0 // NX_DEVICERALTKEYMASK
        case .rightControl:
            return flags.rawValue & 0x2000 != 0 // NX_DEVICERCTLKEYMASK
        case .leftCommand:
            return flags.rawValue & 0x08 != 0 // NX_DEVICELCMDKEYMASK
        case .leftOption:
            return flags.rawValue & 0x20 != 0 // NX_DEVICELALTKEYMASK
        case .leftControl:
            return flags.rawValue & 0x01 != 0 // NX_DEVICELCTLKEYMASK
        }
    }
    #endif

    public var displayName: String {
        switch self {
        case .fn: return "fn 🌐"
        case .rightCommand: return "Right ⌘"
        case .rightOption: return "Right ⌥"
        case .rightControl: return "Right ⌃"
        case .leftCommand: return "Left ⌘"
        case .leftOption: return "Left ⌥"
        case .leftControl: return "Left ⌃"
        }
    }
}
