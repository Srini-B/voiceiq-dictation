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
            return shortcut
        }
        return Self.defaultShortcut(for: action)
    }

    /// Sided shortcuts also collide with a binding that accepts either side.
    public func boundAction(for shortcut: KeyShortcut) -> ShortcutAction? {
        ShortcutAction.allCases.first {
            guard let bound = self.shortcut(for: $0) else { return false }
            return bound.keyCode == shortcut.keyCode && bound.modifiers == shortcut.modifiers
        }
    }

    public func set(_ shortcut: KeyShortcut, for action: ShortcutAction) {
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
