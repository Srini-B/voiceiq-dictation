import CryptoKit
import Foundation
import os
import VoiceIQSpeech

enum LocalModelInstallError: LocalizedError {
    case insufficientSpace(required: Int64)
    case httpStatus(Int)
    case corrupted(String)

    var errorDescription: String? {
        switch self {
        case .insufficientSpace(let required):
            let size = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
            #if os(macOS)
            return "Free up space and try again. Allow \(size) for downloads and recording."
            #else
            return "Not enough free storage. The model needs \(size)."
            #endif
        case .httpStatus(let code):
            return "The server returned HTTP \(code)."
        case .corrupted(let path):
            return "\(path) failed verification."
        }
    }

    /// Folds system errors into the cases the UI shows. Cancellation maps to
    /// `CancellationError` so callers treat it as a user action, not a failure.
    static func normalize(_ error: Error, for manifest: LocalModelManifest) -> Error {
        if error is CancellationError || error is LocalModelInstallError { return error }
        let ns = error as NSError
        switch (ns.domain, ns.code) {
        case (NSURLErrorDomain, NSURLErrorCancelled):
            return CancellationError()
        case (NSURLErrorDomain, NSURLErrorCannotWriteToFile),
             (NSCocoaErrorDomain, NSFileWriteOutOfSpaceError),
             (NSPOSIXErrorDomain, Int(ENOSPC)):
            #if os(macOS)
            return LocalModelInstallError.insufficientSpace(required: LocalModelInstaller.retrySpace(for: manifest))
            #else
            return LocalModelInstallError.insufficientSpace(required: manifest.totalBytes)
            #endif
        default:
            return error
        }
    }
}

/// File work for one model's manifest. Everything here runs off the main actor.
/// Each manifest has its own root folder, so models never touch each other's files.
enum LocalModelInstaller {
    private static let stagingPrefix = ".staging-"
    #if os(macOS)
    private static let downloads = OSAllocatedUnfairLock<[URL: LocalModelManifest]>(initialState: [:])
    #endif

    /// Cheap readiness check: the marker matches the pinned revision and every
    /// file has its pinned size. Hashes are checked once, before publishing.
    static func isInstalled(_ manifest: LocalModelManifest) -> Bool {
        let directory = manifest.installDirectory
        let marker = directory.appendingPathComponent(LocalModelManifest.markerName)
        guard let data = try? Data(contentsOf: marker),
              String(decoding: data, as: UTF8.self) == manifest.revision else { return false }
        return manifest.files.allSatisfy { file in
            let url = directory.appendingPathComponent(file.path)
            let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64
            return size == file.size
        }
    }

    /// Clears staging folders left by a crash or quit, folders from other
    /// revisions, and the retired model this one replaced.
    static func removeStaleItems(_ manifest: LocalModelManifest) {
        let fileManager = FileManager.default
        if let replaces = manifest.replaces {
            try? fileManager.removeItem(at: manifest.rootDirectory.deletingLastPathComponent()
                .appendingPathComponent(replaces, isDirectory: true))
        }
        let root = manifest.rootDirectory
        guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return }
        for name in names where name != manifest.revision {
            try? fileManager.removeItem(at: root.appendingPathComponent(name))
        }
    }

    /// Removes the model and the prepared copies Core ML made of it. The cache
    /// cannot be split by model, so the others are prepared again on their
    /// next load.
    static func removeAll(_ manifest: LocalModelManifest) throws {
        try removePreparedModels()
        let root = manifest.rootDirectory
        guard FileManager.default.fileExists(atPath: root.path) else { return }
        try FileManager.default.removeItem(at: root)
    }

    /// Every model the app can download.
    static let allManifests: [LocalModelManifest] = LocalSpeechModel.allCases.map(\.manifest) + [.speakerDiarizer]

    /// Where the process that loads the models keeps its caches: Core ML's
    /// prepared copies (`com.apple.e5rt.e5bundlecache`, written on a model's
    /// first load) and Metal's shader cache. On the Mac that is the
    /// `VoiceiQLocalSpeech` helper's own folder, which holds nothing else; on
    /// iOS the models load in the app, so only the Core ML folder is ours to
    /// remove.
    static var preparedModelCache: URL {
        if let root = FileLayout.overrideRoot { return root.appendingPathComponent("PreparedModels", isDirectory: true) }
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        #if os(macOS)
        return caches.appendingPathComponent("io.blue.voiceiq.localspeech", isDirectory: true)
        #else
        return caches.appendingPathComponent(Bundle.main.bundleIdentifier ?? "", isDirectory: true)
            .appendingPathComponent("com.apple.e5rt.e5bundlecache", isDirectory: true)
        #endif
    }

    /// A cache that is already gone counts as removed.
    static func removePreparedModels() throws {
        do {
            try FileManager.default.removeItem(at: preparedModelCache)
        } catch CocoaError.fileNoSuchFile {
        }
    }

    /// At launch: the prepared copies outlive their models when a model was
    /// deleted by a build that left them (0.7.13 and earlier) or by hand.
    static func removeUnusedPreparedModels() {
        guard !allManifests.contains(where: isInstalled) else { return }
        try? removePreparedModels()
    }

    /// Downloads every file into a staging folder, verifies each one, then
    /// renames the folder into place. `progress` receives total bytes received.
    static func install(_ manifest: LocalModelManifest, progress: @escaping @Sendable (Int64) -> Void) async throws {
        let fileManager = FileManager.default
        let root = manifest.rootDirectory
        let staging = root.appendingPathComponent(stagingPrefix + UUID().uuidString, isDirectory: true)
        let downloader = LocalModelFileDownloader()
        defer { downloader.invalidate() }
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
            #if os(macOS)
            // Each model has its own store. Two simultaneous starts must not
            // both count the same free bytes, even before the first file arrives.
            try downloads.withLock { active in
                try checkFreeSpace(at: root, for: [manifest] + active.values)
                active[staging] = manifest
            }
            defer { downloads.withLock { $0[staging] = nil } }
            #else
            try checkFreeSpace(at: root, required: manifest.totalBytes)
            #endif
            var completed: Int64 = 0
            for file in manifest.files {
                try Task.checkCancellation()
                let destination = staging.appendingPathComponent(file.path)
                try fileManager.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
                let base = completed
                try await downloader.download(manifest.remoteURL(for: file), to: destination) { written in
                    progress(base + min(written, file.size))
                }
                try verify(destination, against: file)
                completed += file.size
                progress(completed)
            }
            try Task.checkCancellation()
            try Data(manifest.revision.utf8)
                .write(to: staging.appendingPathComponent(LocalModelManifest.markerName), options: .atomic)
            let target = manifest.installDirectory
            if fileManager.fileExists(atPath: target.path) {
                try fileManager.removeItem(at: target)
            }
            try fileManager.moveItem(at: staging, to: target)
        } catch {
            try? fileManager.removeItem(at: staging)
            throw LocalModelInstallError.normalize(error, for: manifest)
        }
    }

    #if os(macOS)
    fileprivate static func retrySpace(for manifest: LocalModelManifest) -> Int64 {
        // The install's defer has removed this attempt. Other downloads may still be running.
        downloads.withLock { requiredSpace(for: [manifest] + $0.values) }
    }

    private static func requiredSpace(for models: [LocalModelManifest]) -> Int64 {
        let full = models.contains { $0.directoryName == LocalModelManifest.cohereTranscribe2GGUF.directoryName }
        let reserve: Int64 = full ? 2_147_483_648 : 1_073_741_824
        return models.reduce(reserve) { $0 + $1.totalBytes }
    }

    static func checkFreeSpace(at url: URL, for models: [LocalModelManifest],
                               read: (URL) throws -> Int64? = RecordingSpace.available) throws {
        let required = requiredSpace(for: models)
        guard let available = try read(url), available >= required else {
            throw LocalModelInstallError.insufficientSpace(required: required)
        }
    }
    #else
    private static func checkFreeSpace(at url: URL, required: Int64) throws {
        let values = try url.resourceValues(forKeys: [
            .volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey,
        ])
        let available = values.volumeAvailableCapacityForImportantUsage
            ?? values.volumeAvailableCapacity.map(Int64.init)
        let headroom: Int64 = 64 * 1_024 * 1_024
        if let available, available < required + headroom {
            throw LocalModelInstallError.insufficientSpace(required: required)
        }
    }
    #endif

    private static func verify(_ url: URL, against file: LocalModelManifest.File) throws {
        let size = (try FileManager.default.attributesOfItem(atPath: url.path))[.size] as? Int64
        guard size == file.size, try sha256(of: url) == file.sha256 else {
            throw LocalModelInstallError.corrupted(file.path)
        }
    }

    /// Streams the file in 1 MiB chunks so a multi-hundred-MB encoder never sits in memory.
    private static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try autoreleasepool { try handle.read(upToCount: 1 << 20) }
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

/// One `URLSessionDownloadTask` at a time, with byte progress from the delegate.
/// Redirects to the Hugging Face CDN follow the session default.
final class LocalModelFileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private struct Pending {
        let task: URLSessionDownloadTask
        let destination: URL
        let onBytes: @Sendable (Int64) -> Void
        let continuation: CheckedContinuation<Void, Error>
        var lastReported: Int64 = 0
        var finishError: Error?
    }

    private let lock = NSLock()
    private var pending: Pending?
    private var session: URLSession!

    override init() {
        super.init()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.httpMaximumConnectionsPerHost = 1
        // The iPhone asks before a download starts on cellular data, then lets
        // it run on any network (`CellularDownloadConsent`).
        configuration.allowsCellularAccess = true
        configuration.allowsExpensiveNetworkAccess = true
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        session = URLSession(configuration: configuration, delegate: self, delegateQueue: queue)
    }

    /// The session retains its delegate until invalidated.
    func invalidate() {
        session.invalidateAndCancel()
    }

    /// A dropped connection resumes from the bytes already fetched, up to
    /// `retries` times with growing waits, instead of failing the whole install.
    static let retries = 4
    private static let transient: Set<URLError.Code> = [
        .networkConnectionLost, .timedOut, .notConnectedToInternet, .cannotConnectToHost, .dnsLookupFailed,
    ]

    func download(_ url: URL, to destination: URL, onBytes: @escaping @Sendable (Int64) -> Void) async throws {
        var resumeData: Data?
        for attempt in 0... {
            do {
                return try await fetch(url, resumeData: resumeData, to: destination, onBytes: onBytes)
            } catch let error as URLError where Self.transient.contains(error.code) && attempt < Self.retries {
                resumeData = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data
                Log.transcription.notice("model download interrupted (\(error.code.rawValue)), retry \(attempt + 1) \(resumeData == nil ? "from the start" : "resuming", privacy: .public)")
                try await Task.sleep(for: .seconds(1 << attempt))
            }
        }
        throw CancellationError()
    }

    private func fetch(_ url: URL, resumeData: Data?, to destination: URL, onBytes: @escaping @Sendable (Int64) -> Void) async throws {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock {
                    let task = resumeData.map { session.downloadTask(withResumeData: $0) } ?? session.downloadTask(with: url)
                    pending = Pending(task: task, destination: destination, onBytes: onBytes, continuation: continuation)
                    task.resume()
                }
                // The cancellation handler runs first, with nothing to cancel,
                // when the task was cancelled before this point.
                if Task.isCancelled { cancelCurrent() }
            }
        } onCancel: {
            cancelCurrent()
        }
    }

    private func cancelCurrent() {
        lock.withLock { pending?.task.cancel() }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let report: (@Sendable (Int64) -> Void)? = lock.withLock {
            guard var current = pending,
                  totalBytesWritten - current.lastReported >= 1 << 20 else { return nil }
            current.lastReported = totalBytesWritten
            pending = current
            return current.onBytes
        }
        report?(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.withLock {
            guard var current = pending else { return }
            let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
            if !(200..<300).contains(status) {
                current.finishError = LocalModelInstallError.httpStatus(status)
            } else {
                // The temporary file is deleted when this method returns.
                do {
                    try? FileManager.default.removeItem(at: current.destination)
                    try FileManager.default.moveItem(at: location, to: current.destination)
                } catch {
                    current.finishError = error
                }
            }
            pending = current
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let current = lock.withLock({ () -> Pending? in
            defer { pending = nil }
            return pending
        }) else { return }
        if let error = error ?? current.finishError {
            current.continuation.resume(throwing: error)
        } else {
            current.continuation.resume()
        }
    }
}
