#if os(iOS)
import Foundation

/// iOS cannot capture other apps' screens, so dictation carries no screen text.
/// Same shape as the macOS collector so the coordinator needs no branches.
final class ScreenContextCollector {
    let capture = ScreenTextCapture()
    init(vocabulary: [String] = []) {}
    func start() {}
    func stop() {}
    func cancel() {}
}

/// A keyboard extension is never offered secure text fields, so the app
/// never dictates into a password field on iOS.
public enum PasswordField {
    public static var isFocused: Bool { false }
}
#endif
