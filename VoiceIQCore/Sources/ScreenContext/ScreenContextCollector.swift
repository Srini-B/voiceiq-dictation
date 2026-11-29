#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

/// Reads the screen while the user speaks, as text from Vision OCR: the
/// window in front at the start, then each window, tab or channel that comes
/// to the front and stays. Only the frontmost window, so other apps on the
/// display (a password manager, a chat) are never read. `ScreenReads` decides
/// which window is read when and which pages are kept. The OCR runs during
/// the recording, so key-up does not wait for it. Text replaced screenshots
/// because any image attached to the dictation call made gemini-3.8-flash
/// think on almost every call (2026-11-26).
@MainActor
public final class ScreenContextCollector {
    /// What has been read, for the dictation's context.
    public let capture = ScreenTextCapture()

    private let maxDimension: Int
    private let vocabulary: [String]
    private var reads = ScreenReads()
    private var watch: Task<Void, Never>?
    private var read: Task<Void, Never>?
    private var skipping = false

    /// `vocabulary`: Dictionary terms, so OCR spells them as listed.
    public init(maxDimension: Int = 3200, vocabulary: [String] = []) {
        self.maxDimension = max(1, maxDimension)
        self.vocabulary = vocabulary
    }

    public func start() {
        guard watch == nil else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            Log.screen.info("screen context unavailable because Screen Recording access was denied")
            return
        }
        // A timer, not a notification: no notification tells of a new tab or
        // of another window of the same app coming to the front.
        watch = Task { [weak self] in
            while !Task.isCancelled, self?.look() != nil {
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    /// Key-up: nothing new is read. A window being read for the first time
    /// is still finished, since the prompt is built only once the transcript
    /// is there (`ScreenTextCapture.settle`), and stopped when that wait is
    /// over. Any other read, and one that has run too long to arrive in
    /// time, is stopped now so its OCR does not compete with the dictation.
    public func stop() {
        watch?.cancel()
        watch = nil
        guard reads.waitsForRead(at: Self.now) else { return cancel() }
        capture.ended()
        Task {
            try? await Task.sleep(for: .seconds(ScreenReads.lastReadWait))
            self.cancel()
        }
    }

    /// The dictation was dropped: nothing more is read.
    public func cancel() {
        watch?.cancel()
        watch = nil
        read?.cancel()
        read = nil
        capture.set(reads.texts, readingNewPage: false)
    }

    private func look() {
        let allowed = Self.mayRead()
        if !allowed, !skipping {
            Log.screen.info("screen context skipped: VoiceiQ, secure input or a password manager is in front")
        }
        skipping = !allowed
        guard let window = reads.tick(front: allowed ? Self.frontWindow() : nil, at: Self.now) else { return }
        capture.set(reads.texts, readingNewPage: reads.waitsForRead(at: Self.now))
        // Holds the collector until the text is in, so a read still running
        // at key-up is kept after the coordinator lets the collector go.
        read = Task {
            let started = Self.now
            let text = await self.text(of: window)
            guard !Task.isCancelled else { return }
            self.reads.finished(window, text: text, at: Self.now)
            self.capture.set(self.reads.texts, readingNewPage: false)
            if !text.isEmpty {
                Log.screen.info("read screen context (\(text.count, privacy: .public) characters in \(Int((Self.now - started) * 1000), privacy: .public) ms, \(self.reads.texts.count, privacy: .public) kept)")
            }
        }
    }

    /// The window's text, empty when it could not or may not be read.
    private func text(of front: FrontWindow) async -> String {
        let pixelsPerPoint = NSScreen.main?.backingScaleFactor ?? 2
        let maxDimension = CGFloat(maxDimension)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            guard !Task.isCancelled,
                  let window = content.windows.first(where: { $0.windowID == front.id }) else { return "" }
            // OCR reads small text only at the display's own pixels.
            let longest = max(window.frame.width, window.frame.height) * pixelsPerPoint
            let scale = pixelsPerPoint * min(1, maxDimension / max(1, longest))
            let configuration = SCStreamConfiguration()
            configuration.width = max(1, Int(window.frame.width * scale))
            configuration.height = max(1, Int(window.frame.height * scale))
            configuration.showsCursor = false
            let image = try await SCScreenshotManager.captureImage(
                contentFilter: SCContentFilter(desktopIndependentWindow: window),
                configuration: configuration
            )
            // Checked again: the app, the window or the tab in front can
            // change during the awaits, and the picture is of what is there now.
            guard !Task.isCancelled, Self.mayRead(), reads.isReading(Self.frontWindow()) else { return "" }
            return await ScreenText.read(image, vocabulary: vocabulary)
        } catch is CancellationError {
        } catch {
            Log.screen.info("screen context capture failed: \(String(describing: error), privacy: .public)")
        }
        return ""
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    /// Never a password field's screen, a password manager, or VoiceiQ itself.
    private static func mayRead() -> Bool {
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        return !SecureInput.isActive && front != Bundle.main.bundleIdentifier
            && !(front.map(passwordManagers.contains) ?? false)
    }

    private static let passwordManagers: Set<String> = [
        "com.1password.1password", "com.agilebits.onepassword7", "com.apple.Passwords",
        "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.dashlanephonefinal",
        "org.keepassxc.keepassxc", "in.sinew.Enpass-Desktop", "com.apple.keychainaccess",
    ]

    /// The frontmost app's front window, the one being dictated into or
    /// looked at, with the title the window server gives it.
    private static func frontWindow() -> FrontWindow? {
        guard let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                        kCGNullWindowID) as? [[String: Any]] else { return nil }
        // Layer 0, visible and big enough to be a document, not a helper window.
        let window = windows.first(where: {
            let bounds = $0[kCGWindowBounds as String] as? [String: CGFloat]
            return ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid
                && ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
                && (($0[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0
                && (bounds?["Width"] ?? 0) >= 200 && (bounds?["Height"] ?? 0) >= 100
        })
        guard let id = (window?[kCGWindowNumber as String] as? NSNumber)?.uint32Value else { return nil }
        return FrontWindow(id: id, title: window?[kCGWindowName as String] as? String ?? "")
    }
}

enum ScreenText {
    /// The screen's text, one line per recognised line, top to bottom.
    /// Accurate recognition needs the Neural Engine; where it fails (a
    /// virtual Mac), the fast recognizer reads it instead. Cancelling the
    /// calling task cancels the recognition.
    static func read(_ image: CGImage, vocabulary: [String]) async -> String {
        for level in [VNRequestTextRecognitionLevel.accurate, .fast] {
            nonisolated(unsafe) let request = VNRecognizeTextRequest()
            request.recognitionLevel = level
            request.usesLanguageCorrection = true
            request.customWords = vocabulary
            let read = await withTaskCancellationHandler {
                await Task.detached(priority: .utility) {
                    (try? VNImageRequestHandler(cgImage: image).perform([request])) != nil
                }.value
            } onCancel: {
                request.cancel()
            }
            guard !Task.isCancelled else { return "" }
            guard read else { continue }
            let lines = (request.results ?? []).sorted {
                $0.boundingBox.maxY != $1.boundingBox.maxY ? $0.boundingBox.maxY > $1.boundingBox.maxY
                    : $0.boundingBox.minX < $1.boundingBox.minX
            }
            return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
        }
        return ""
    }
}
#endif
