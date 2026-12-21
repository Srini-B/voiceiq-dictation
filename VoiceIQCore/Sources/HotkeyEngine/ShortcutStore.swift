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

    public func boundAction(for shortcut: KeyShortcut, excluding action: ShortcutAction? = nil) -> ShortcutAction? {
        ShortcutAction.allCases.first {
            guard $0 != action else { return false }
            return self.shortcut(for: $0)?.hasSameKeys(as: shortcut) == true
        }
    }

    func rejectionMessage(_ candidate: KeyShortcut, for action: ShortcutAction,
                          character: (Int) -> String? = KeyShortcut.layoutCharacter) -> String? {
        if action == .fixTypedText {
            switch candidate.keyCode {
            case 0...9, 11...17, 31, 32, 34, 35, 37, 38, 40, 45, 46:
                if candidate.modifiers.count >= 2 && !candidate.modifiers.contains(.command) { break }
                fallthrough
            default: return "Choose a letter with at least two of ⌃⌥⇧"
            }
        }
        if let taken = boundAction(for: candidate, excluding: action) {
            return "\(candidate.displayString) is already used by \(taken.displayName)."
        }
        for trigger in SettingsStore.dictationTriggers(in: defaults) {
            if case .modifier = trigger, action != .fixTypedText { continue }
            guard trigger.conflicts(with: .combo(candidate)) else { continue }
            return "\(candidate.displayString) is already used for dictation."
        }
        return nil
    }

    /// A nil shortcut restores the default. A conflict leaves the current assignment intact.
    @discardableResult public func set(_ shortcut: KeyShortcut?, for action: ShortcutAction) -> String? {
        if let candidate = shortcut ?? Self.defaultShortcut(for: action),
           let reason = rejectionMessage(candidate, for: action) { return reason }
        if let shortcut {
            guard let data = try? encoder.encode(shortcut) else { return "Couldn’t save the shortcut." }
            defaults.set(data, forKey: key(for: action))
        } else {
            defaults.removeObject(forKey: key(for: action))
        }
        NotificationCenter.default.post(name: .voiceIQShortcutDidChange, object: action)
        return nil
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
