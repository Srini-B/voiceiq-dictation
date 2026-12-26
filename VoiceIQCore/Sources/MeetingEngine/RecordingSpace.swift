import Foundation
import os

#if os(macOS)
enum RecordingSpace: Equatable {
    case normal, low, critical

    static func available(at folder: URL) throws -> Int64? {
        // A signed test run can lower the reported capacity without filling the disk.
        if CloudSync.isDisabledForTests, let root = FileLayout.testDataFolder,
           let text = try? String(contentsOf: root.appendingPathComponent("free-bytes"), encoding: .utf8),
           let bytes = Int64(text.trimmingCharacters(in: .whitespacesAndNewlines)) { return bytes }
        let attributes = try FileManager.default.attributesOfFileSystem(forPath: folder.path)
        return (attributes[.systemFreeSize] as? NSNumber)?.int64Value
    }

    // One outstanding read per recording. A slow volume can't hold up the next meeting.
    @MainActor static func watch(_ folder: URL, interval: Duration = .seconds(30),
                                 read: @escaping @Sendable (URL) throws -> Int64? = available,
                                 changed: @escaping @MainActor (RecordingSpace) -> Void) -> Task<Void, Never> {
        Task {
            var previous = RecordingSpace.normal
            while !Task.isCancelled {
                let bytes = await Task.detached(priority: .utility) { try? read(folder) }.value
                guard !Task.isCancelled else { return }
                if let bytes {
                    let space: RecordingSpace = bytes < 50_000_000 ? .critical : bytes < 100_000_000 ? .low : .normal
                    if space != previous { changed(space); previous = space }
                    if space == .critical { return }
                }
                try? await Task.sleep(for: interval)
            }
        }
    }
}

#endif

/// Both I/O queues can fail before the main actor gets to Stop. A manual Stop
/// also checks this after draining the queues, including the last buffer.
final class MeetingWriteFailure: Sendable {
    private let failed = OSAllocatedUnfairLock(initialState: false)
    private let stop: @MainActor @Sendable () -> Void

    init(stop: @escaping @MainActor @Sendable () -> Void) { self.stop = stop }
    var occurred: Bool { failed.withLock { $0 } }

    func report(_ error: Error) {
        let first = failed.withLock { seen in
            defer { seen = true }
            return !seen
        }
        guard first else { return }
        Log.meeting.error("meeting audio write failed: \(String(describing: error), privacy: .public)")
        Task { @MainActor in stop() }
    }
}
