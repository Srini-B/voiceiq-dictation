import Combine
import Foundation
import Network

/// The offline queue (F1, critic reconciliation #5): drains on network-restored
/// and on launch; one session at a time; drained results NOTIFY and land in
/// History — never auto-insert (focus is long gone). Simple policy: no exponential
/// ladders; the network path monitor IS the retry signal.
@MainActor
public final class RetryQueue {
    private let store: HistoryStore
    private let transcription: TranscriptionServicing
    private let hasKey: @Sendable () -> Bool
    private let monitor = NWPathMonitor()
    /// A drain or a manual retry is sending a recording.
    public private(set) var draining = false
    private var lastPathSatisfied = false
    private var scheduledDrain: Task<Void, Never>?
    private var serviceObserver: AnyCancellable?
    private var serviceChangedWhileBusy = false

    /// The text of each dictation a drain recovered, oldest first.
    public var onDrained: (([String]) -> Void)?
    /// Fired once per blocked drain: the queue hit an account-level wall
    /// (auth/daily quota). Unattempted rows stay queued for the next signal.
    public var onDrainBlocked: ((TranscriptionError) -> Void)?

    public init(store: HistoryStore, transcription: TranscriptionServicing,
                hasKey: @escaping @Sendable () -> Bool = { KeychainStore.hasModelKey }) {
        self.store = store
        self.transcription = transcription
        self.hasKey = hasKey
    }

    // Approval can arrive between a dictation's key check and its History write.
    static let waitingForApproval = Notification.Name("VoiceIQ.dictationWaitingForApproval")

    public func start() {
        let queued = NotificationCenter.default.publisher(for: Self.waitingForApproval)
        serviceObserver = KeychainStore.serviceChanges.merge(with: queued).sink { @Sendable [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, self.hasKey() else { return }
                if self.draining { self.serviceChangedWhileBusy = true }
                else { await self.drain() }
            }
        }
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor [weak self] in
                guard let self else { return }
                let satisfied = path.status == .satisfied
                let cameOnline = satisfied && !self.lastPathSatisfied
                self.lastPathSatisfied = satisfied
                if cameOnline {
                    Log.history.info("RetryQueue: network restored — draining")
                    await self.drain()
                }
            }
        }
        monitor.start(queue: .main)
        Task { await drain() } // launch drain
    }

    /// A per-minute throttle clears by itself, so the network path monitor is
    /// no signal for it. This is the one timed retry the queue has.
    public func scheduleDrain(after seconds: TimeInterval) {
        scheduledDrain?.cancel()
        scheduledDrain = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            Log.history.info("RetryQueue: rate-limit wait over — draining")
            await self?.drain()
        }
    }

    // A key can arrive while a previous attempt is returning an auth error.
    private func finishAttempt() {
        draining = false
        if serviceChangedWhileBusy {
            serviceChangedWhileBusy = false
            Task { if hasKey() { await drain() } }
        }
    }

    public func drain() async {
        guard !draining else { return }
        draining = true
        defer { finishAttempt() }

        let retryable = store.retryableRecords()
        guard !retryable.isEmpty else { return }
        var recovered: [String] = []
        var blocker: TranscriptionError?
        defer {
            // A user may delete an earlier result while the next one is uploading.
            let texts = recovered.compactMap { store.record(id: $0)?.displayText }
            if !texts.isEmpty { onDrained?(texts) }
            if let blocker { onDrainBlocked?(blocker) }
        }

        for record in retryable {
            switch await process(record) {
            case .recovered:
                recovered.append(record.id)
            case .stillOffline:
                Log.history.info("RetryQueue: still offline — pausing drain")
                return
            case .rateLimited(let wait):
                Log.history.info("RetryQueue: rate limited — draining again in \(Int(wait))s")
                scheduleDrain(after: wait)
                return
            case .blocked(let error):
                // Auth/daily-quota walls apply to every remaining row: stop, keep
                // their queued status, tell the user ONCE — never silently convert
                // "will retry automatically" into permanent failures.
                Log.history.warning("RetryQueue: drain blocked (\(String(describing: error)))")
                blocker = error
                return
            case .failed, .skipped:
                continue
            }
        }
    }

    /// Manual per-item retry (History context menu) — works on any record.
    /// Shares the draining guard so a manual retry can't double-process a record
    /// the drain is already sending (audit L20).
    /// History's Retry: transcribes the recording again, including one that
    /// already succeeded (the user retries because the text came out wrong).
    /// A finished dictation keeps its text and status unless the new attempt
    /// succeeds.
    public func retrySingle(_ record: DictationRecord) async -> RetryOutcome {
        guard !draining else { return .busy }
        draining = true
        defer { finishAttempt() }
        switch await process(record, again: true) {
        case .recovered(let text):
            return .recovered(text: text)
        case .stillOffline:
            return .stillOffline
        case .rateLimited(let wait):
            scheduleDrain(after: wait)
            return .rateLimited(retryIn: wait)
        case .blocked(let error):
            onDrainBlocked?(error)
            return .blocked(error)
        case .failed:
            return .failed
        case .skipped:
            return .alreadyDone
        }
    }

    /// User-facing outcome of a manual Retry — a silent no-op reads as broken.
    public enum RetryOutcome {
        case stillOffline, failed, alreadyDone, busy
        /// No approved key, quota or balance.
        case blocked(TranscriptionError)
        /// The new text, also written to the History row.
        case recovered(text: String)
        /// The throttle named its wait; a drain is already scheduled for it.
        case rateLimited(retryIn: TimeInterval)
    }

    /// Whether History's Retry can do anything for `record`: transcribe its
    /// recording again, or recover the words of an unfinished dictation that
    /// was transcribed before the audio went. A finished dictation without
    /// its audio has nothing to retry (`process` answers `.failed`).
    public static func canRetry(_ record: DictationRecord) -> Bool {
        if FileManager.default.fileExists(atPath: FileLayout.audioCAF(in: record.folderURL).path),
           SessionMeta.read(from: record.folderURL)?.retryContext != nil { return true }
        guard record.rawTranscript != nil, let status = SessionMeta.Status(rawValue: record.status) else { return false }
        return !finishedStatuses.contains(status)
    }

    /// Delivered one way or another; the drain leaves these alone.
    private static let finishedStatuses: Set<SessionMeta.Status> = [
        .inserted, .copiedToClipboard, .awaitingChip, .heldSecure, .recovered,
    ]

    private enum ProcessResult {
        case recovered(String), stillOffline, blocked(TranscriptionError), failed, skipped
        case rateLimited(TimeInterval)
    }

    /// The server's Retry-After plus slack, or a full minute when it gave none.
    private static func rateLimitWait(_ retryAfter: TimeInterval?) -> TimeInterval {
        (retryAfter ?? 60) + 2
    }

    /// `again`: a manual Retry, which transcribes even a finished dictation.
    /// The drain passes false and only picks up unfinished ones.
    private func process(_ record: DictationRecord, again: Bool = false) async -> ProcessResult {
        let folder = record.folderURL
        guard var meta = SessionMeta.read(from: folder) else { return .skipped }
        func persist() -> Bool { store.save(meta: meta, folder: folder, retry: true) }
        let finished = Self.finishedStatuses.contains(meta.status)
        // Re-read status from disk: a concurrent path may have finished it already.
        if finished, !again {
            return .skipped
        }
        // Transcript already exists (crash after transcription, audio since
        // purged): recover the WORDS instead of dead-ending on missing audio.
        let cafURL = FileLayout.audioCAF(in: folder)
        if finished, !FileManager.default.fileExists(atPath: cafURL.path) {
            return .failed // audio purged: nothing to transcribe again; keep the text
        }
        if meta.rawTranscript != nil, !finished {
            meta.status = .recovered
            meta.errorCode = nil
            guard persist() else { return .skipped }
            return .recovered(meta.cleanedTranscript ?? meta.rawTranscript ?? "")
        }
        guard FileManager.default.fileExists(atPath: cafURL.path) else {
            meta.status = .failed
            meta.errorCode = "audio_purged"
            _ = persist()
            return .failed
        }
        guard let context = meta.retryContext else {
            if !finished {
                meta.status = .failed
                meta.errorCode = "local_only"
                meta.errorMessage = LegacyOfflineRoute.notice
                _ = persist()
            }
            return .failed
        }
        do {
            let scope = UsageScope(activity: .dictation, sessionID: meta.id.uuidString)
            let result = try await UsageMeter.$scope.withValue(scope) {
                try await transcription.transcribe(
                    audioURL: cafURL,
                    durationSeconds: meta.audioDurationSeconds
                        ?? FileLayout.estimatedDuration(ofCAF: cafURL)
                        ?? 60,
                    context: context
                )
            }
            meta.rawTranscript = result.rawTranscript
            meta.cleanedTranscript = result.cleanedTranscript
            meta.modelID = result.modelID
            meta.steps = nil // the earlier attempt's steps did not produce this text
            meta.errorCode = nil
            meta.errorMessage = result.notice
            // .recovered, NOT .awaitingChip: the text was never put on the
            // clipboard, so no chip may promise "Ready to paste". A finished
            // dictation keeps its status: it was delivered, just differently.
            if !finished { meta.status = .recovered }
            guard persist() else { return .skipped }
            return .recovered(result.cleanedTranscript)
        } catch let error as TranscriptionError {
            // A finished dictation keeps its text; only report the failure.
            if finished {
                switch error {
                case .offline, .network, .timeout: return .stillOffline
                case .rateLimitedTransient(let retryAfter): return .rateLimited(Self.rateLimitWait(retryAfter))
                case .approvalRequired, .auth, .rateLimitedDaily, .noBalance: return .blocked(error)
                default: return .failed
                }
            }
            func waiting(_ code: String, _ result: ProcessResult) -> ProcessResult {
                // A manual retry of a failed or cancelled row must not opt it into automatic retry.
                if meta.status == .queuedForRetry, meta.errorCode != code {
                    meta.errorCode = code
                    meta.errorMessage = nil
                    guard persist() else { return .skipped }
                }
                return result
            }
            switch error {
            case .offline, .network, .timeout:
                return waiting("offline", .stillOffline)
            case .rateLimitedTransient(let retryAfter):
                return waiting("rate_limit", .rateLimited(Self.rateLimitWait(retryAfter)))
            case .approvalRequired: return waiting("approval", .blocked(error))
            case .rateLimitedDaily, .noBalance: return waiting("quota", .blocked(error))
            case .auth:
                meta.status = .failed
                meta.errorCode = "auth"
                meta.errorMessage = nil
                guard persist() else { return .skipped }
                return .blocked(error)
            case .modelUnavailable(let model, let detail):
                meta.status = .failed
                meta.errorCode = "model"
                meta.errorMessage = detail ?? "model \(model) not accessible"
            case .badRequest(let message):
                // Permanent (audit #3): mark failed so the queue never spins on it.
                meta.status = .failed
                meta.errorCode = "bad_request"
                meta.errorMessage = message
                Log.history.warning("RetryQueue: permanent failure for \(meta.id, privacy: .public): \(message, privacy: .private)")
            default:
                meta.status = .failed
                meta.errorCode = "retry_\(String(describing: error))"
            }
            _ = persist()
            return .failed
        } catch {
            // Non-TranscriptionError (e.g. FLAC encode on a corrupt CAF): mark it
            // failed so the queue never spins on it (audit L3).
            Log.history.error("RetryQueue: unexpected error \(error)")
            if finished { return .failed }
            meta.status = .failed
            meta.errorCode = "retry_unexpected"
            _ = persist()
            return .failed
        }
    }
}
