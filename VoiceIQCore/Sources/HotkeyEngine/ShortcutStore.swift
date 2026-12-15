import Foundation

public enum ShortcutAction: String, CaseIterable, Sendable {
    case pasteLastTranscript
    case meetingToggle
    case fixTypedText

    public var displayName: String {
        switch self {
        case .pasteLastTranscript: return "Paste last transcript"
        case .meetingToggle: return "Meeting recording"
        case .fixTypedText: return "Fix typed text"
        }
    }
}

public extension Notification.Name {
    static let voiceIQShortcutDidChange = Notification.Name("voiceIQShortcutDidChange")
}

public final class ShortcutStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func shortcut(for action: ShortcutAction) -> KeyShortcut? {
        if let data = defaults.data(forKey: key(for: action)),
           let shortcut = try? decoder.decode(KeyShortcut.self, from: data) {
            if action == .fixTypedText && !Self.allowedFixShortcut(shortcut) { return nil }
            return shortcut
        }
        return Self.defaultShortcut(for: action)
    }

    /// Sided shortcuts also collide with a binding that accepts either side.
    public func boundAction(for shortcut: KeyShortcut, excluding action: ShortcutAction? = nil) -> ShortcutAction? {
        ShortcutAction.allCases.first {
            guard $0 != action, let bound = self.shortcut(for: $0) else { return false }
            return bound.keyCode == shortcut.keyCode && bound.modifiers == shortcut.modifiers
        }
    }

    // Keep Command shortcuts, navigation, app switching and single-modifier
    // editing commands available even when the focused app changes.
    private static func allowedFixShortcut(_ shortcut: KeyShortcut) -> Bool {
        guard shortcut.modifiers.count >= 2, !shortcut.modifiers.contains(.command) else { return false }
        switch shortcut.keyCode {
        case 0...9, 11...17, 31, 32, 34, 35, 37, 38, 40, 45, 46: return true
        default: return false
        }
    }

    public func rejectionMessage(_ shortcut: KeyShortcut, for action: ShortcutAction) -> String? {
        if action == .fixTypedText && !Self.allowedFixShortcut(shortcut) {
            return "Choose a letter with at least two of ⌃⌥⇧"
        }
        return conflicts(shortcut, for: action) ? "In use. Try again…" : nil
    }

    public func conflicts(_ shortcut: KeyShortcut, for action: ShortcutAction, dictation: DictationTrigger? = nil) -> Bool {
        let trigger = dictation ?? SettingsStore.dictationTrigger(in: defaults)
        if boundAction(for: shortcut, excluding: action) != nil { return true }
        if action == .fixTypedText {
            guard Self.allowedFixShortcut(shortcut) else { return true }
            if case .modifier(let key) = trigger {
                switch key {
                case .leftCommand, .rightCommand, .fn: return false
                case .leftOption, .rightOption: return shortcut.modifiers.contains(.option)
                case .leftControl, .rightControl: return shortcut.modifiers.contains(.control)
                }
            }
        }
        guard case .combo(let key) = trigger else { return false }
        return key.keyCode == shortcut.keyCode && key.modifiers == shortcut.modifiers
    }

    public func set(_ shortcut: KeyShortcut, for action: ShortcutAction) {
        if action == .fixTypedText && conflicts(shortcut, for: action) { return }
        guard let data = try? encoder.encode(shortcut) else { return }
        defaults.set(data, forKey: key(for: action))
        NotificationCenter.default.post(name: .voiceIQShortcutDidChange, object: action)
    }

    public func reset(_ action: ShortcutAction) {
        defaults.removeObject(forKey: key(for: action))
        NotificationCenter.default.post(name: .voiceIQShortcutDidChange, object: action)
    }

    public static func defaultShortcut(for action: ShortcutAction) -> KeyShortcut? {
        switch action {
        case .fixTypedText: return nil
        case .pasteLastTranscript:
            return KeyShortcut(keyCode: 9, modifiers: [.command, .shift])
        case .meetingToggle:
            return KeyShortcut(keyCode: 46, modifiers: [.option])
        }
    }

    private func key(for action: ShortcutAction) -> String {
        "shortcut.\(action.rawValue)"
    }
}
