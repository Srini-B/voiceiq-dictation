import CoreML
import CryptoKit
import Foundation
import Network
import Observation
import VoiceIQBridge
import VoiceIQCore

// Smart context autocorrect's typing model (Hex's HexTypingLM-38M, `TypingLMModelStore`),
// got onto the iPhone by the app: the keyboard makes no network request and compiles
// nothing. Adapted from Hex's `ios/HEXMobile/TypingLMDownload.swift` (anomalyco/hex
// a70b93f1, MIT): the same pinned release, checks, unpacking and completion marker, so the
// keyboard's `KeyboardNeuralLM` loads exactly what Hex's app would have put there.

/// What `TypingLMModelStore` (compiled into the app too) reads from the keyboard's glue.
enum KeyboardBridge {
    static let appGroup = SharedStore.appGroupID
}

/// `TypingLMBudget.requiredLimit` reads it; the keyboard's own value is in its glue.
nonisolated enum KeyboardParakeetBudget {
    static var requiredLimit: Int { (91 + 16 + 24) * 1_048_576 }
}

nonisolated enum TypingLMInstaller {
    enum InstallError: Error, Equatable {
        case badStatus(Int)
        case sizeMismatch(got: Int64, expected: Int64)
        case checksumMismatch
        case invalidBundle
        case compileFailed(String)
    }

    /// A model package is a handful of files; anything past these is not the release.
    static let archiveLimits = CleanupV3Archive.Limits(entries: 128, bytes: 256 << 20)
    /// The zip (70 MB), what it unpacks to (79 MB) and the compiled copy (72 MB) are all on
    /// disk for a moment, with room to spare.
    static let freeSpaceNeeded: Int64 = 300_000_000

    static func partialURL(in root: URL, release: TypingLMModelStore.Release = TypingLMModelStore.release) -> URL {
        root.appendingPathComponent("\(release.asset).partial", isDirectory: false)
    }

    private static func stagingURL(in root: URL) -> URL {
        root.appendingPathComponent(".\(TypingLMModelStore.folderName).unpacking", isDirectory: true)
    }

    /// Downloads (`fetch` writes the zip to the URL it is given), verifies size and SHA-256
    /// before reading anything in it, unpacks, writes the tokenizer table the keyboard maps,
    /// compiles, and marks the folder complete last, so the keyboard never loads half of one.
    static func install(
        release: TypingLMModelStore.Release = TypingLMModelStore.release,
        root: URL = TypingLMModelStore.modelsRoot,
        fetch: (URL) async throws -> Void,
        preparing: () -> Void = {}
    ) async throws {
        let fm = FileManager.default
        try TypingLMModelStore.prepareRoot(root)
        let target = root.appendingPathComponent(TypingLMModelStore.folderName, isDirectory: true)
        if TypingLMModelStore.installed(in: target, release: release, requiresMarker: true) != nil { return }

        let partial = partialURL(in: root, release: release)
        if fileSize(partial) ?? 0 > release.bytes { try? fm.removeItem(at: partial) }
        try await fetch(partial)
        try Task.checkCancellation()
        do {
            try verify(partial, release: release)
        } catch {
            try? fm.removeItem(at: partial)
            throw error
        }
        preparing()

        let staging = stagingURL(in: root)
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        do {
            try CleanupV3Archive.unpack(
                archive: partial, destination: staging, roots: TypingLMModelStore.archiveEntries, limits: archiveLimits
            )
            let package = staging.appendingPathComponent(TypingLMModelStore.packageName, isDirectory: true)
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: package.path, isDirectory: &isFolder), isFolder.boolValue,
                  [TypingLMModelStore.tokenizerName, TypingLMModelStore.metadataName, TypingLMModelStore.licensesName]
                      .allSatisfy({ fm.fileExists(atPath: staging.appendingPathComponent($0).path) }) else {
                throw InstallError.invalidBundle
            }
            let json = try Data(contentsOf: staging.appendingPathComponent(TypingLMModelStore.tokenizerName))
            guard let table = try? TypingLMTokenizer.compile(tokenizerJSON: json), TypingLMTokenizer(table: table) != nil else {
                throw InstallError.invalidBundle
            }
            try table.write(to: staging.appendingPathComponent(TypingLMModelStore.tokenizerTableName), options: .atomic)
            try Task.checkCancellation()

            let compiled: URL
            do {
                compiled = try await MLModel.compileModel(at: package)
            } catch {
                throw InstallError.compileFailed(error.localizedDescription)
            }
            try fm.moveItem(at: compiled, to: staging.appendingPathComponent(release.compiledName, isDirectory: true))
            try fm.removeItem(at: package)
            try Task.checkCancellation()

            if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
            try fm.moveItem(at: staging, to: target)
            try Data(release.sha256.utf8).write(
                to: target.appendingPathComponent(TypingLMModelStore.completeMarker), options: .atomic
            )
            try? fm.removeItem(at: partial)
        } catch {
            try? fm.removeItem(at: staging)
            // A zip that verified but would not unpack or compile is no use kept; one a
            // cancel interrupted is still good to resume from.
            if !(error is CancellationError) { try? fm.removeItem(at: partial) }
            throw error
        }
    }

    static func verify(_ archive: URL, release: TypingLMModelStore.Release) throws {
        let got = fileSize(archive) ?? 0
        guard got == release.bytes else { throw InstallError.sizeMismatch(got: got, expected: release.bytes) }
        guard try sha256(of: archive) == release.sha256 else { throw InstallError.checksumMismatch }
    }

    /// Deletes the model and anything a download left. The marker goes first, so a keyboard
    /// that looks meanwhile finds nothing to load.
    static func remove(root: URL = TypingLMModelStore.modelsRoot) {
        let fm = FileManager.default
        let target = root.appendingPathComponent(TypingLMModelStore.folderName, isDirectory: true)
        try? fm.removeItem(at: target.appendingPathComponent(TypingLMModelStore.completeMarker))
        for url in [target, stagingURL(in: root), partialURL(in: root)] { try? fm.removeItem(at: url) }
    }

    /// Downloads the release's zip to `partial`, from where an earlier try stopped.
    static func fetchArchive(
        release: TypingLMModelStore.Release = TypingLMModelStore.release,
        to partial: URL,
        overCellular: Bool,
        allowsLowData: Bool,
        progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let offset = fileSize(partial) ?? 0
        guard offset < release.bytes else { return }
        var request = URLRequest(url: release.downloadURL)
        // Without the user's yes to cellular data, the request itself can't use cellular or a
        // hotspot: a route change before or during it fails it instead. Low Data Mode only
        // stops the automatic download; a Download the user taps may use it.
        request.allowsCellularAccess = overCellular
        request.allowsExpensiveNetworkAccess = overCellular
        request.allowsConstrainedNetworkAccess = allowsLowData
        if offset > 0 { request.setValue("bytes=\(offset)-", forHTTPHeaderField: "Range") }
        let writer = TypingLMArchiveWriter(url: partial, offset: offset, expected: release.bytes, progress: progress)
        try await writer.run(request, session: .shared)
    }

    static func fileSize(_ url: URL) -> Int64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value
    }

    static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let chunk = try handle.read(upToCount: 4 << 20), !chunk.isEmpty { hasher.update(data: chunk) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func bytesOnDisk(_ url: URL) -> Int64 {
        guard let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in files {
            total += Int64((try? file.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
        }
        return total
    }

    static func freeBytes() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        return (try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
            .volumeAvailableCapacityForImportantUsage
    }
}

/// Writes a download to its `.partial` as it arrives, never past the size the release names.
private nonisolated final class TypingLMArchiveWriter: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private let url: URL
    private let offset: Int64
    private let expected: Int64
    private let progress: @Sendable (Double) -> Void
    private var handle: FileHandle?
    private var written: Int64 = 0
    private var reported = 0.0
    private var failure: Error?
    private var continuation: CheckedContinuation<Void, Error>?
    /// How the task ended, kept when it ended before `run` was waiting for it (a cancel at once).
    private var ended: Result<Void, Error>?

    init(url: URL, offset: Int64, expected: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.url = url
        self.offset = offset
        self.expected = expected
        self.progress = progress
        if !FileManager.default.fileExists(atPath: url.path) {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    func run(_ request: URLRequest, session: URLSession) async throws {
        let task = session.dataTask(with: request)
        task.delegate = self
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let ended: Result<Void, Error>? = lock.withLock {
                    if self.ended == nil { self.continuation = continuation }
                    return self.ended
                }
                if let ended { return continuation.resume(with: ended) }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let opened: Bool = lock.withLock {
            guard status == 200 || status == 206, let handle = try? FileHandle(forWritingTo: url) else {
                failure = TypingLMInstaller.InstallError.badStatus(status)
                return false
            }
            // 200 is the whole file: start again from the beginning.
            let start = status == 206 ? offset : 0
            try? handle.truncate(atOffset: UInt64(start))
            _ = try? handle.seekToEnd()
            written = start
            self.handle = handle
            return true
        }
        completionHandler(opened ? .allow : .cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let share: Double? = lock.withLock {
            guard let handle else { return nil }
            guard written + Int64(data.count) <= expected else {
                failure = TypingLMInstaller.InstallError.sizeMismatch(got: written + Int64(data.count), expected: expected)
                dataTask.cancel()
                return nil
            }
            do {
                try handle.write(contentsOf: data)
            } catch {
                failure = error
                dataTask.cancel()
                return nil
            }
            written += Int64(data.count)
            let share = Double(written) / Double(expected)
            guard share - reported >= 0.01 || written == expected else { return nil }
            reported = share
            return share
        }
        if let share { progress(share) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, result): (CheckedContinuation<Void, Error>?, Error?) = lock.withLock {
            try? handle?.close()
            handle = nil
            defer { self.continuation = nil }
            let result = failure ?? error
            if self.continuation == nil { ended = result.map { .failure($0) } ?? .success(()) }
            return (self.continuation, result)
        }
        if let result { continuation?.resume(throwing: result) } else { continuation?.resume() }
    }
}

/// The typing model's download as Settings › Keyboard & Permissions shows it. It starts by
/// itself, on launch and each time the app comes forward, on Wi-Fi (not cellular, a personal
/// hotspot or Low Data Mode) on iPhones that run the model, with room on disk; its request
/// can't use anything else, so leaving Wi-Fi fails it, and it goes on from where it was when
/// Wi-Fi is back. Download uses Wi-Fi, or cellular once the user says yes; Remove deletes it
/// and keeps the automatic download off until Download.
@MainActor
@Observable
final class TypingModelDownload {
    static let shared = TypingModelDownload()
    /// Hex's key, set by Remove.
    static let removedByUserKey = "experiments.smartContextAutocorrect.removed"

    enum State: Equatable {
        case idle
        case downloading(Double)
        /// Downloaded and checked: unpacking and compiling.
        case preparing
        case failed
    }

    private(set) var state = State.idle
    /// Bumped when what is on the iPhone changed, so the view reads it again.
    private(set) var revision = 0
    /// Wi-Fi, cellular or offline, as the cellular-data question reads it.
    private(set) var network = CellularDownloadConsent.Network.unknown
    @ObservationIgnored private var constrained = false
    @ObservationIgnored private var task: Task<Void, Never>?
    /// The last run stopped, or a removal: the next run or removal waits for it to finish, so
    /// two never share the `.partial` and the staging folder.
    @ObservationIgnored private var draining: Task<Void, Never>?
    @ObservationIgnored private var generation = 0
    /// Cancel was tapped: no automatic start again until the app is launched anew.
    @ObservationIgnored private var cancelledThisLaunch = false
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private let defaults = UserDefaults(suiteName: SharedStore.appGroupID)

    var isEligible: Bool { TypingLMHardwareGate.isEligible() }

    var isInstalled: Bool {
        _ = revision
        return TypingLMModelStore.installed() != nil
    }

    var installedBytes: Int64 {
        _ = revision
        return TypingLMInstaller.bytesOnDisk(TypingLMModelStore.directory)
    }

    private init() {
        monitor.pathUpdateHandler = { [weak self] path in
            let network = CellularDownloadConsent.Network(
                satisfied: path.status == .satisfied, cellular: path.usesInterfaceType(.cellular), expensive: path.isExpensive
            )
            let constrained = path.isConstrained
            MainActor.assumeIsolated { self?.networkChanged(network, constrained: constrained) }
        }
        monitor.start(queue: .main)
    }

    /// On launch and each time the app becomes active.
    func startAutomaticallyIfNeeded() {
        guard network == .wifi, !constrained, state == .idle, !isInstalled, !cancelledThisLaunch,
              defaults?.bool(forKey: Self.removedByUserKey) != true,
              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        begin(automatic: true, overCellular: false)
    }

    /// Download, tapped. `overCellular`: the user said yes to cellular data; otherwise the
    /// request uses Wi-Fi only. Offline it shows the connection message and starts nothing.
    func start(overCellular: Bool = false) {
        defaults?.removeObject(forKey: Self.removedByUserKey)
        cancelledThisLaunch = false
        guard task == nil, isEligible, !isInstalled else { return }
        guard network != .offline else {
            state = .failed
            return
        }
        if state == .failed { state = .idle }
        begin(automatic: false, overCellular: overCellular)
    }

    func cancel() {
        cancelledThisLaunch = true
        stop()
    }

    func remove() {
        defaults?.set(true, forKey: Self.removedByUserKey)
        stop()
        let prior = draining
        draining = Task.detached(priority: .utility) { [weak self] in
            await prior?.value
            TypingLMInstaller.remove()
            await MainActor.run { self?.revision += 1 }
        }
    }

    private func networkChanged(_ network: CellularDownloadConsent.Network, constrained: Bool) {
        self.network = network
        self.constrained = constrained
        // Off Wi-Fi a Wi-Fi-only request fails by itself, keeping its `.partial` to resume
        // from; checking and preparing a complete download need no network and finish.
        if network == .wifi, !constrained { startAutomaticallyIfNeeded() }
    }

    private func begin(automatic: Bool, overCellular: Bool) {
        guard task == nil, isEligible, !isInstalled else { return }
        if let free = TypingLMInstaller.freeBytes(), free < TypingLMInstaller.freeSpaceNeeded {
            if !automatic { state = .failed }
            return
        }
        generation += 1
        let run = generation
        state = .downloading(0)
        let onProgress: @Sendable (Double) -> Void = { [weak self] share in
            Task { @MainActor [weak self] in self?.show(.downloading(share), run: run) }
        }
        let onPreparing: @Sendable () -> Void = { [weak self] in
            Task { @MainActor [weak self] in self?.show(.preparing, run: run) }
        }
        let prior = draining
        task = Task.detached(priority: .utility) { [weak self] in
            await prior?.value
            if Task.isCancelled { return }
            var next = State.idle
            do {
                try await TypingLMInstaller.install(
                    fetch: { try await TypingLMInstaller.fetchArchive(
                        to: $0, overCellular: overCellular, allowsLowData: !automatic, progress: onProgress
                    ) },
                    preparing: onPreparing
                )
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                // An automatic try that failed stays quiet and tries again next time.
                next = automatic ? .idle : .failed
            }
            await self?.finish(next, run: run)
        }
    }

    private func show(_ next: State, run: Int) {
        guard task != nil, run == generation else { return }
        if case .downloading(let shown) = state, case .downloading(let share) = next, share <= shown { return }
        if state == .preparing, case .downloading = next { return }
        state = next
    }

    private func finish(_ next: State, run: Int) {
        guard run == generation else { return }
        task = nil
        state = next
        revision += 1
        // A keyboard that set a load aside may try this copy.
        defaults?.removeObject(forKey: KeyboardNeuralLMKeys.loading)
    }

    private func stop() {
        generation += 1
        if let task {
            task.cancel()
            draining = task
        }
        task = nil
        state = .idle
    }
}

/// `KeyboardNeuralLM.loadingKey`, which the app doesn't compile.
enum KeyboardNeuralLMKeys {
    static let loading = "experiments.smartContextAutocorrect.loading"
}
