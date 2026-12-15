import Foundation

public enum ShortcutAction: String, CaseIterable, Sendable {
    case pasteLastTranscript
    case meetingToggle

    public var displayName: String {
        switch self {
        case .pasteLastTranscript: return "Paste last transcript"
        case .meetingToggle: return "Meeting recording"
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

    public func shortcut(for action: ShortcutAction) -> KeyShortcut {
        if let data = defaults.data(forKey: key(for: action)),
           let shortcut = try? decoder.decode(KeyShortcut.self, from: data) {
            return shortcut
        }
        return Self.defaultShortcut(for: action)
    }

    public func boundAction(for shortcut: KeyShortcut, excluding action: ShortcutAction? = nil) -> ShortcutAction? {
        ShortcutAction.allCases.first {
            guard $0 != action else { return false }
            let bound = self.shortcut(for: $0)
            return bound.hasSameKeys(as: shortcut)
        }
    }

    /// A nil shortcut restores the default. A conflict leaves the current assignment intact.
    public func set(_ shortcut: KeyShortcut?, for action: ShortcutAction) -> String? {
        let candidate = shortcut ?? Self.defaultShortcut(for: action)
        if let taken = boundAction(for: candidate, excluding: action) {
            return "\(candidate.displayString) is already used by \(taken.displayName)."
        }
        for case .combo(let bound) in SettingsStore.dictationTriggers(in: defaults) where bound.hasSameKeys(as: candidate) {
            return "\(candidate.displayString) is already used for dictation."
        }
        if let shortcut {
            guard let data = try? encoder.encode(shortcut) else { return "Couldn’t save the shortcut." }
            defaults.set(data, forKey: key(for: action))
        } else {
            defaults.removeObject(forKey: key(for: action))
        }
        NotificationCenter.default.post(name: .voiceIQShortcutDidChange, object: action)
        return nil
    }

    public static func defaultShortcut(for action: ShortcutAction) -> KeyShortcut {
        switch action {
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
