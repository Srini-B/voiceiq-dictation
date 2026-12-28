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
            liveApp = appRunning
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
        asksToStop = signal == .ioStopped && liveApp && now >= since.addingTimeInterval(5)
            && now < since.addingTimeInterval(15) && now >= lastSound.addingTimeInterval(5)
        guard now >= since.addingTimeInterval(fast ? 5 : 20),
              now >= lastSound.addingTimeInterval(fast ? 5 : 45) else {
            deadline = nil
            return false
        }
        if let deadline { return now >= deadline }
        deadline = now.addingTimeInterval(fast ? 10 : 30)
        return false
    }
}
