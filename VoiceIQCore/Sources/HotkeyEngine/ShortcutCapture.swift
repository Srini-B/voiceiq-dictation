import Foundation
import os

/// Process-wide "a Settings row is recording a shortcut" flag.
///
/// Most presses reach the Settings window's local monitor. The session tap
/// delivers the mic key directly because macOS can take it before the window.
/// One owner at a time: beginning a capture posts
/// `voiceIQShortcutCaptureDidBegin` so any other row still listening stops.
public enum ShortcutCapture {
    private static let owner = OSAllocatedUnfairLock<UUID?>(initialState: nil)

    static var current: UUID? { owner.withLock { $0 } }
    public static var isActive: Bool { current != nil }

    public static func begin(owner id: UUID) {
        owner.withLock { $0 = id }
        NotificationCenter.default.post(name: .voiceIQShortcutCaptureDidBegin, object: id)
    }

    /// Clears the flag only if `id` still owns it, so a row that lost the
    /// capture to another row cannot end that row's capture on disappear.
    public static func end(owner id: UUID) {
        owner.withLock { if $0 == id { $0 = nil } }
    }
}

public extension Notification.Name {
    static let voiceIQMicrophoneKeyCaptured = Notification.Name("io.blue.voiceiq.microphoneKeyCaptured")
    static let voiceIQShortcutCaptureDidBegin = Notification.Name("io.blue.voiceiq.shortcutCaptureDidBegin")
}
