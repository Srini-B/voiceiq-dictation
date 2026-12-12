#if os(macOS)
import AppKit
import Foundation
import os

/// Pauses Music and Spotify while the user dictates and plays again only the
/// ones it paused. Muting silences the speaker but the song runs on; pausing
/// keeps the user's place.
///
/// Apple Events go through `/usr/bin/osascript` off the main actor, so the
/// first one asks the user to let VoiceiQ control that app, and a player that
/// isn't running is never asked (or launched). Adapted from Hex, MIT licence,
/// Copyright (c) 2026 Christopher Langton
/// (github.com/anomalyco/hex, src/audio/recording_environment.rs).
@MainActor
public final class MediaPause {
    enum Player: String, CaseIterable {
        case music = "Music"
        case spotify = "Spotify"

        var bundleID: String {
            switch self {
            case .music: return "com.apple.Music"
            case .spotify: return "com.spotify.client"
            }
        }
    }

    /// Every script runs here, one at a time and in the order asked, so the
    /// play after one dictation can never land after the next one's pause.
    nonisolated private static let scripts = DispatchQueue(label: "io.blue.voiceiq.media-pause", qos: .userInitiated)

    // The pause result must reach the queued play without a main-actor hop:
    // the main thread may already be waiting for playback before exit.
    private var pendingPause: OSAllocatedUnfairLock<[Player]>?
    private let playback = DispatchGroup()

    private let runningPlayers: () -> [Player]
    private let run: @Sendable (String) -> String?

    public convenience init() {
        self.init(runningPlayers: Self.runningPlayers, run: Self.run)
    }

    init(runningPlayers: @escaping () -> [Player], run: @escaping @Sendable (String) -> String?) {
        self.runningPlayers = runningPlayers
        self.run = run
    }

    public func pause() {
        guard pendingPause == nil else { return }
        let running = runningPlayers()
        guard !running.isEmpty else { return }
        let result = OSAllocatedUnfairLock(initialState: [Player]())
        pendingPause = result
        let script = Self.pauseScript(for: running)
        Self.scripts.async { [run] in
            let output = run(script) ?? ""
            let players = output.split(separator: ",")
                .compactMap { Player(rawValue: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            guard !players.isEmpty else { return }
            result.withLock { $0 = players }
            Log.audio.info("paused \(players.map(\.rawValue).joined(separator: ", "), privacy: .public) while dictating")
        }
    }

    public func resume() {
        guard let result = pendingPause else { return }
        pendingPause = nil
        let running = Set(runningPlayers())
        Self.scripts.async(group: playback) { [run] in
            let script = result.withLock { $0 }.filter(running.contains)
                .map { "try\n  tell application \"\($0.rawValue)\" to play\nend try" }
                .joined(separator: "\n")
            if !script.isEmpty { _ = run(script) }
        }
    }

    public func resumeForTermination() {
        resume()
        if playback.wait(timeout: .now() + .milliseconds(750)) == .timedOut {
            Log.audio.notice("Timed out resuming media before quit")
        }
    }

    nonisolated static func pauseScript(for players: [Player]) -> String {
        var script = "set pausedPlayers to {}\n"
        for player in players {
            script += """
            try
              tell application "\(player.rawValue)"
                if player state is playing then
                  pause
                  set end of pausedPlayers to "\(player.rawValue)"
                end if
              end tell
            end try

            """
        }
        return script + "return pausedPlayers\n"
    }

    private static func runningPlayers() -> [Player] {
        let bundleIDs = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return Player.allCases.filter { bundleIDs.contains($0.bundleID) }
    }

    /// The script's output, or nil when it failed (for example the user
    /// declined to let VoiceiQ control the player).
    nonisolated private static func run(_ script: String) -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script]
        let output = Pipe()
        let errors = Pipe()
        process.standardOutput = output
        process.standardError = errors
        do {
            try process.run()
        } catch {
            Log.audio.error("MediaPause: osascript did not start: \(error.localizedDescription, privacy: .public)")
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        let errorData = errors.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(decoding: errorData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            Log.audio.notice("MediaPause: script failed: \(message, privacy: .public)")
            return nil
        }
        return String(decoding: data, as: UTF8.self)
    }
}
#endif
