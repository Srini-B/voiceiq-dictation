import Foundation
import VoiceIQSpeech

public enum LocalModelSupport {
    /// The package's deployment targets already guarantee macOS 14 and iOS 17.
    public static var isAvailable: Bool {
        #if arch(arm64)
        return true
        #else
        return false
        #endif
    }

}

public enum LocalModelState: Equatable, Sendable {
    case unsupported
    case notDownloaded
    /// Fraction of all model bytes received and verified so far, 0...1.
    case downloading(progress: Double)
    case ready
    case deleting
    case failed(String)
}

/// Owns one downloaded model or pack. Nothing here downloads or loads it on its
/// own: downloads start only from `download()`, and inference code loads it
/// from the folder `acquireSession` returns. Each store has its own folder and
/// state, so one download or delete never affects another.
@MainActor
public final class LocalModelStore: ObservableObject {
    /// Who spoke when, for meetings: it tells the far side's speakers apart
    /// in AssemblyAI's transcript.
    public static let speakerDiarizer = LocalModelStore(manifest: .speakerDiarizer, displayName: "Speaker Separation (pyannote community-1)")

    public let displayName: String
    private(set) var deletionFailed = false
    @Published public private(set) var state: LocalModelState {
        didSet {
            if case .failed = state { deletionFailed = oldValue == .deleting }
            else { deletionFailed = false }
            if (state == .ready || oldValue == .deleting), manifest.repository == "dkaraush/tinyasr" {
                NotificationCenter.default.post(name: .gtSettingDidChange, object: TinyASRChoice.key)
            }
        }
    }
    private let manifest: LocalModelManifest

    /// Total size of every file a download fetches.
    public var downloadBytes: Int64 { manifest.totalBytes }

    private var downloadTask: Task<Void, Never>?
    private var deleteTask: Task<Void, Never>?
    private var cleanupTask: Task<Void, Never>?
    private var sessions: [UUID: @Sendable () async -> Void] = [:]

    init(manifest: LocalModelManifest, displayName: String) {
        self.displayName = displayName
        self.manifest = manifest
        guard LocalModelSupport.isAvailable || manifest.repository == "dkaraush/tinyasr" else {
            state = .unsupported
            return
        }
        state = LocalModelInstaller.isInstalled(manifest) ? .ready : .notDownloaded
        cleanupTask = Task.detached(priority: .utility) { LocalModelInstaller.removeStaleItems(manifest) }
    }

    /// The verified model folder, or nil when the model is absent, damaged, or
    /// being deleted. `cancel` is called if the model is deleted mid-session;
    /// it must stop all use of the folder before returning.
    public func acquireSession(id: UUID,
                               cancel: @escaping @Sendable () async -> Void) -> URL? {
        guard canAcquire() else { return nil }
        sessions[id] = cancel
        return manifest.installDirectory
    }

    /// `acquireSession` would succeed now. A ready model whose files have gone reads as not downloaded again, so
    /// the user can download it anew.
    func canAcquire() -> Bool {
        guard state == .ready, deleteTask == nil else { return false }
        guard LocalModelInstaller.isInstalled(manifest) else {
            state = .notDownloaded
            return false
        }
        return sessions.isEmpty
    }

    public func releaseSession(id: UUID) {
        sessions[id] = nil
    }

    /// The cellular data alert for this model is up, waiting for the user.
    public var awaitsCellularAnswer: Bool {
        #if os(iOS)
        CellularModelDownloads.shared.pending === self
        #else
        false
        #endif
    }

    /// On an iPhone on cellular data, a download that has not started yet
    /// waits for the user to confirm it (`CellularModelDownloads`).
    public func download() {
        guard canStartDownload else { return }
        #if os(iOS)
        switch CellularModelDownloads.shared.tap(self, id: manifest.directoryName) {
        case .start: break
        case .ask: return
        case .offline:
            state = .failed("No internet connection. Connect and try again.")
            return
        }
        #endif
        startDownload()
    }

    #if os(iOS)
    /// The user agreed to download over cellular data.
    func startConfirmedDownload() {
        guard canStartDownload else { return }
        CellularModelDownloads.shared.confirmed(id: manifest.directoryName)
        startDownload()
    }
    #endif

    private var canStartDownload: Bool {
        guard downloadTask == nil, deleteTask == nil else { return false }
        switch state {
        case .notDownloaded, .failed: return true
        case .unsupported, .downloading, .ready, .deleting: return false
        }
    }

    private func startDownload() {
        state = .downloading(progress: 0)
        let manifest = manifest
        downloadTask = Task { [weak self] in
            await self?.cleanupTask?.value
            let outcome: LocalModelState
            do {
                try await LocalModelInstaller.install(manifest) { bytes in
                    Task { @MainActor in self?.report(bytes: bytes) }
                }
                outcome = .ready
            } catch is CancellationError {
                outcome = .notDownloaded
            } catch {
                outcome = .failed(error.localizedDescription)
            }
            guard let self else { return }
            self.downloadTask = nil
            #if os(iOS)
            // A failed download keeps its consent: Retry carries it on.
            if outcome == .ready || outcome == .notDownloaded {
                CellularModelDownloads.shared.ended(id: manifest.directoryName)
            }
            #endif
            // A delete in progress owns the state until it finishes.
            if self.deleteTask == nil { self.state = outcome }
        }
    }

    public func cancelDownload() {
        downloadTask?.cancel()
    }

    /// Stops any download, waits for every active session to cancel, then
    /// removes the model.
    public func deleteModel() async {
        if let deleteTask {
            await deleteTask.value
            return
        }
        guard state != .unsupported else { return }
        let task = Task { [self] in
            state = .deleting
            downloadTask?.cancel()
            await downloadTask?.value
            let cancels = Array(sessions.values)
            sessions.removeAll()
            await withTaskGroup(of: Void.self) { group in
                for cancel in cancels { group.addTask { await cancel() } }
            }
            let manifest = manifest
            let removed = await Task.detached(priority: .userInitiated) { () -> Bool in
                (try? LocalModelInstaller.removeAll(manifest)) != nil
            }.value
            deleteTask = nil
            state = removed ? .notDownloaded : .failed("The model could not be deleted.")
        }
        deleteTask = task
        await task.value
    }

    private func report(bytes: Int64) {
        guard case .downloading(let current) = state else { return }
        let progress = min(1, Double(bytes) / Double(manifest.totalBytes))
        if progress > current { state = .downloading(progress: progress) }
    }
}
