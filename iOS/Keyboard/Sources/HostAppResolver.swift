// Adapted from Dictus (github.com/getdictus/dictus-ios, MIT License,
// Copyright (c) 2026 PIVI Solutions). See THIRD_PARTY_NOTICES.md.

import os
import UIKit
import VoiceIQObjC

/// Which app the keyboard is typing into, so the app can send the user back
/// there after the one-time bounce. Uses private UIKit surfaces, all read
/// through `VQPrivateRuntime`: a missing, changed or raising surface means no
/// answer, never a crash.
///
/// Two facts are joined:
/// 1. `_UIKeyboardArbiterClient.currentClientState` names a (bundle ID, pid)
///    pair. On its own it is often stale (Dictus measured 7 of 16 appearances).
/// 2. `_hostProcessIdentifier` on our own input view controller is the host's
///    pid right now.
/// The arbiter's pairs go into a pid table; the current pid is looked up in it.
@MainActor
enum HostAppResolver {
    private static let arbiterClassNames = ["_UIKeyboardArbiterClient", "UIKeyboardArbiterClient"]
    private static let sharedClientSelector = "automaticSharedArbiterClient"
    private static var table = HostPidTable()
    private static let log = Logger(subsystem: "io.blue.voiceiq.ios.keyboard", category: "host")

    /// Call when the keyboard appears.
    static func keyboardWillAppear() {
        let activation = VIQHostArbiterActivation.activate()
        let connection = ensureArbiterConnection()
        log.info("arbiter \(activation, privacy: .public) (load \(VIQHostArbiterActivation.loadTimeOutcome(), privacy: .public)), connection \(connection, privacy: .public)")
        harvest()
    }

    /// Record what the arbiter says now. Cheap; call on every text change.
    static func harvest() {
        guard let state = currentClientState(),
              let bundleID = VQPrivateRuntime.object("sourceBundleIdentifier", of: state) as? String,
              let pid = VQPrivateRuntime.integer("processIdentifier", of: state)?.intValue
        else { return }
        table.record(bundleId: bundleID, forPid: pid)
    }

    /// The host's bundle ID, or nil when it cannot be known for certain.
    static func currentHost(for controller: UIInputViewController) -> String? {
        harvest()
        guard let pid = VQPrivateRuntime.integer("_hostProcessIdentifier", of: controller)?.intValue, pid > 0 else {
            log.info("host unresolved: no host pid")
            KeyboardLog.note("host unresolved: no host pid")
            return nil
        }
        guard let bundleID = table.bundleId(forPid: pid) else {
            log.info("host unresolved: pid \(pid) not in table (\(table.count) known)")
            KeyboardLog.note("host unresolved: pid \(pid) not in table (\(table.count) known)")
            return nil
        }
        return bundleID
    }

    private static func ensureArbiterConnection() -> String {
        guard let client = sharedClient() else { return "no-client" }
        guard VQPrivateRuntime.object("connection", of: client) == nil else { return "connected" }
        return VQPrivateRuntime.perform("startConnection", on: client) ? "started" : "not-started"
    }

    private static func currentClientState() -> Any? {
        sharedClient().flatMap { VQPrivateRuntime.object("currentClientState", of: $0) }
    }

    private static func sharedClient() -> Any? {
        guard let cls = arbiterClassNames.lazy.compactMap({ NSClassFromString($0) }).first else { return nil }
        return VQPrivateRuntime.object(sharedClientSelector, of: cls as AnyObject)
    }
}

/// Bundle IDs by pid, as the arbiter reported them.
///
/// The arbiter is often stale: on appearance it can still name the previous
/// host. But every pair it reports was true, and stays true while that
/// process lives, so entries are kept across appearances and a host seen
/// once in this keyboard process resolves from then on. iOS hands out pids in
/// sequence and wraps only at 99,999, so an entry naming a different, newer
/// process on the same pid would need a wrap within this keyboard's life.
struct HostPidTable {
    static let maxEntries = 64
    private var entries: [Int: String] = [:]
    private var insertionOrder: [Int] = []

    var count: Int { entries.count }

    mutating func record(bundleId: String, forPid pid: Int) {
        guard !bundleId.isEmpty, pid > 0 else { return }
        if entries[pid] == nil {
            insertionOrder.append(pid)
            if insertionOrder.count > Self.maxEntries {
                entries[insertionOrder.removeFirst()] = nil
            }
        }
        entries[pid] = bundleId
    }

    func bundleId(forPid pid: Int) -> String? {
        entries[pid]
    }
}
