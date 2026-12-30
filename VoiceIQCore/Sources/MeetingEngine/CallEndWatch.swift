import Foundation

/// One recording. Only a live source arms the watcher, never an offer,
/// a calendar boundary or silence on the recording tracks.
struct CallEndWatch {
    enum Signal: Equatable {
        case live(appRunning: Bool), ioStopped, inactive, exited, unknown
    }

    private var liveApp: Bool?
    private var kept = false
    private var missingSince: Date?
    private var askedAt: Date?
    private var previous: Signal = .unknown
    private var lastPoll: Date?
    private(set) var deadline: Date?
    private(set) var asksToStop = false

    mutating func resetCountdown() {
        missingSince = nil
        deadline = nil
        asksToStop = false
    }

    mutating func keepRecording() {
        kept = true
        resetCountdown()
    }

    /// Recheck the evidence even on the final tick. Don't count sleep,
    /// a failed query or a relaunch toward a confirmed exit.
    mutating func update(_ signal: Signal, now: Date, lastSound: Date) -> Bool {
        defer { previous = signal; lastPoll = now }
        if case let .live(appRunning) = signal {
            // A helper can keep playing briefly after its owner quits.
            liveApp = appRunning || liveApp == true
            askedAt = nil
            kept = false
        }
        guard let liveApp, !kept, signal == .ioStopped || signal == .inactive || signal == .exited else {
            resetCountdown()
            return false
        }
        if signal != previous || now.timeIntervalSince(lastPoll ?? now) > 8 {
            resetCountdown()
        }
        let fast = signal == .exited && liveApp
        let since = missingSince ?? now
        missingSince = since
        // A released audio client can be a reconnect. Offer a one-click
        // stop for ten seconds without starting or advancing the countdown.
        guard now >= since.addingTimeInterval(fast ? 5 : 20),
              now >= lastSound.addingTimeInterval(fast ? 5 : 45) else {
            deadline = nil
            if let askedAt {
                // Once withdrawn, don't announce again until the call returns.
                asksToStop = asksToStop && now < askedAt.addingTimeInterval(10) && lastSound <= askedAt
            } else if signal == .ioStopped && liveApp && now >= since.addingTimeInterval(5)
                        && now >= lastSound.addingTimeInterval(5) {
                askedAt = now
                asksToStop = true
            }
            return false
        }
        asksToStop = false
        if let deadline { return now >= deadline }
        deadline = now.addingTimeInterval(fast ? 10 : 30)
        return false
    }
}
