import Foundation
import VoiceIQBridge

/// A setting's stored value as it travels through iCloud.
public enum SyncedValue: Codable, Equatable, Sendable {
    case bool(Bool), int(Int), double(Double), string(String), strings([String])
}

/// One setting as iCloud holds it: its value, nil when it is back to the
/// default, and when it changed.
public struct SyncedSetting: Codable, Equatable, Sendable {
    public var value: SyncedValue?
    public var updatedAt: Date

    public init(value: SyncedValue?, updatedAt: Date) {
        self.value = value
        self.updatedAt = updatedAt
    }
}

/// A setting that is the same on every device of the user's.
struct SharedSetting: Sendable {
    enum Kind: Sendable { case bool, int, double, string, strings }

    let key: String
    let kind: Kind
    /// Kept in the App Group, where the iPhone keyboard reads it.
    var inAppGroup = false
    /// Older builds could store this preference before they shared it.
    var previouslyLocal = false

    /// Both apps read these. What carries a dictation where (dictation
    /// source, cleanup source, the on-device model and its language, the
    /// writing model) stays on each device: the same choice means different
    /// things on a device without consent (#184), without the model
    /// downloaded, or without a key, and could send audio to AssemblyAI that
    /// the user meant to keep on that device. Retention stays on each device
    /// too: a change on one must never delete History or audio on another.
    static let both: [SharedSetting] = [
        .init(key: "tidyStyle", kind: .string),
        .init(key: "neutralVoice", kind: .bool),
        .init(key: "dictationLanguage", kind: .string),
    ]

    /// Shared settings of removed features: Voice isolation (0.12.0). Older
    /// builds still read and sync them (`SettingsSyncPlan.retirements`).
    static let retired = ["voiceIsolation"]

    /// Mac preferences, shared with the user's other Macs.
    static let mac: [SharedSetting] = [
        .init(key: "showIdleIndicator", kind: .bool),
        .init(key: "hidePillFromScreenSharing", kind: .bool),
        .init(key: "soundsEnabled", kind: .bool),
        .init(key: "soundVolume", kind: .double),
        .init(key: "muteOtherAudioWhileDictating", kind: .bool),
        .init(key: "pressReturnAfterPaste", kind: .bool),
        .init(key: "pressReturnApps", kind: .strings),
        .init(key: "copyRecoveredToClipboard", kind: .bool),
        .init(key: "meetingDetection", kind: .bool),
        .init(key: "meetingOwnerName", kind: .string),
        .init(key: "meetingSummaryLength", kind: .string, previouslyLocal: true),
    ]

    /// iPhone preferences, the keyboard's switches among them.
    static let iPhone: [SharedSetting] = [
        .init(key: "warmWindowSeconds", kind: .int),
        .init(key: "showsSessionActivity", kind: .bool),
    ] + ["settings.keyboardAutocorrect", "settings.keyboardAutoCapitalization", "experiments.swipeTyping",
         "settings.keyboardHaptics", "settings.keyboardNumberRow", "experiments.typingJournal"]
        .map { SharedSetting(key: $0, kind: .bool, inAppGroup: true) }

    /// The ones this app reads and syncs; another platform's are left alone.
    /// Everything else stays on each device: the speech route and retention
    /// above, the microphone, the dictation key and shortcuts, the pill's place,
    /// anything that needs a permission here (calendar, screen text, pausing
    /// media), the Markdown folder, agent access, onboarding, AssemblyAI
    /// consent (in the Keychain) and debug switches.
    static var here: [SharedSetting] {
        #if os(macOS)
        both + mac
        #else
        both + iPhone
        #endif
    }

    nonisolated(unsafe) private static let appGroup = UserDefaults(suiteName: SharedStore.appGroupID)

    private var defaults: UserDefaults? { inAppGroup ? Self.appGroup : SettingsStore.defaults }

    /// The stored value, nil when the setting is unset or holds another type.
    var value: SyncedValue? {
        let object = defaults?.object(forKey: key)
        switch kind {
        case .bool: return (object as? Bool).map(SyncedValue.bool)
        case .int: return (object as? Int).map(SyncedValue.int)
        case .double: return (object as? Double).map(SyncedValue.double)
        case .string: return (object as? String).map(SyncedValue.string)
        case .strings: return (object as? [String]).map(SyncedValue.strings)
        }
    }

    /// Whether `value` is this setting's type (or the default).
    func accepts(_ value: SyncedValue?) -> Bool {
        switch (kind, value) {
        case (_, nil), (.bool, .bool?), (.int, .int?), (.double, .double?), (.string, .string?), (.strings, .strings?): true
        default: false
        }
    }

    /// Stores a value from another device; nil goes back to the default.
    func apply(_ value: SyncedValue?) {
        let object: Any? = switch value {
        case .bool(let x): x
        case .int(let x): x
        case .double(let x): x
        case .string(let x): x
        case .strings(let x): x
        case nil: nil
        }
        if inAppGroup {
            defaults?.set(object, forKey: key)
        } else {
            // Logs and posts the change, so open screens and the dictation
            // engine follow it as they follow a local edit.
            SettingsStore.set(object, forKey: key)
        }
    }
}

/// What one reconcile does: the record to keep, the values to store here, and
/// the settings iCloud should hold (only those that differ from it).
struct SettingsSyncPlan: Equatable {
    var ledger: [String: SyncedSetting]
    var apply: [String: SyncedValue?]
    var upload: [String: SyncedSetting]

    /// - Parameters:
    ///   - current: this app's shared settings as stored now (`SharedSetting.here`).
    ///   - ledger: the record of the last reconcile; nil before the first.
    ///   - remote: what iCloud holds; empty before its first download.
    ///   - existingInstall: onboarding was finished before this build.
    ///   - cloudSeen: iCloud's first download has finished, so `remote` is
    ///     what iCloud holds.
    ///   - launchedAt: when this launch started the sync.
    ///   - changedAt: when a change to a setting was last seen, if earlier
    ///     than `now`; such a change is stamped then.
    ///   - refused: settings whose value in iCloud this build cannot store
    ///     (`SharedSetting.accepts`): a later build changed its type. Such a
    ///     value is neither stored nor recorded here, and while it is the
    ///     newer one this device's value does not go up over it.
    ///
    /// A value that differs from the record changed here since then and is
    /// stamped `now`, or just after the time it replaces when this device's
    /// clock is behind. Per setting the later change wins.
    ///
    /// The first reconcile has no record. On an install that finished
    /// onboarding before (an update to this build), every setting counts as
    /// the oldest change, `distantPast`, unset ones as their default. Equal
    /// times are two such settings, and each device keeps its own: updating
    /// changes nothing the user set, and the next edit on either device
    /// syncs. On a new install or a reinstall, unset settings write nothing,
    /// so they take iCloud's, and onboarding's defaults never beat a restored
    /// value.
    ///
    /// Until iCloud's first download has finished, only edits made since this
    /// launch go up: they are the newest. Anything older, an update's
    /// settings or a record restored from a backup, waits, so it never
    /// replaces a newer value iCloud has not shown yet. An update's unset
    /// settings never go up: absent already means the default.
    static func make(current: [String: SyncedValue?], ledger: [String: SyncedSetting]?,
                     remote: [String: SyncedSetting], now: Date, existingInstall: Bool,
                     cloudSeen: Bool, launchedAt: Date, changedAt: [String: Date] = [:],
                     refused: Set<String> = [], previouslyLocal: Set<String> = []) -> SettingsSyncPlan {
        var local = ledger?.filter { current[$0.key] != nil } ?? [:]
        for (key, value) in current {
            // Discovering an old preference on upgrade isn't a user edit.
            let previous = ledger?[key]
            if previous == nil, changedAt[key] == nil, ledger == nil || previouslyLocal.contains(key) {
                if value != nil || (ledger == nil && existingInstall) {
                    local[key] = SyncedSetting(value: value, updatedAt: .distantPast)
                }
                continue
            }
            // A change seen while settling counts even when it ended back at
            // the recorded value: it is still the latest choice.
            guard changedAt[key] != nil || (previous.map({ $0.value != value }) ?? (value != nil)) else { continue }
            let after = previous.map { $0.updatedAt.addingTimeInterval(0.001) } ?? .distantPast
            local[key] = SyncedSetting(value: value, updatedAt: max(changedAt[key] ?? now, after))
        }

        var merged = local, apply: [String: SyncedValue?] = [:], upload: [String: SyncedSetting] = [:]
        for (key, theirs) in remote where current[key] != nil && !refused.contains(key) {
            guard local[key].map({ theirs.updatedAt > $0.updatedAt }) ?? true else { continue }
            merged[key] = theirs
            if let stored = current[key], stored != theirs.value { apply[key] = theirs.value }
        }
        for (key, mine) in local where remote[key].map({ mine.updatedAt > $0.updatedAt }) ?? true {
            let mayGo = mine.updatedAt == .distantPast ? cloudSeen && mine.value != nil
                                                       : cloudSeen || mine.updatedAt >= launchedAt
            if mayGo { upload[key] = mine }
        }
        return SettingsSyncPlan(ledger: merged, apply: apply, upload: upload)
    }

    /// What iCloud should hold for settings of removed features: each one at
    /// its default, stamped `now`, unless iCloud already holds the default.
    /// A device still on an older build takes that as the latest change and
    /// turns the setting off, instead of syncing its own value back.
    ///
    /// Nothing until iCloud's first download has finished: before it, a
    /// value this device wrote would count as proof of that download on the
    /// next launch, and the download could bring an older device's value.
    static func retirements(held: [String: SyncedSetting], keys: [String], now: Date,
                            cloudSeen: Bool) -> [String: SyncedSetting] {
        guard cloudSeen else { return [:] }
        var writes: [String: SyncedSetting] = [:]
        for key in keys where held[key].map({ $0.value != nil }) ?? true {
            // Just after the value it replaces when that device's clock is
            // ahead, or the older build keeps its value.
            let after = held[key].map { $0.updatedAt.addingTimeInterval(0.001) } ?? .distantPast
            writes[key] = SyncedSetting(value: nil, updatedAt: max(now, after))
        }
        return writes
    }
}

/// Keeps the user's settings the same on their devices, and brings them back
/// after a reinstall, through the iCloud key-value store `DictionarySync`
/// uses: one value per shared setting (`SharedSetting`), `settings.v1.<key>`,
/// with its value and when it changed. Always on: there is no setting.
/// Without an iCloud account the settings stay local, and they sync once
/// there is one. Writing rules and the Dictionary, prioritized words
/// included, have their own values (`WritingRulesSync`, `DictionarySync`).
///
/// One value per setting means a write only ever replaces the settings this
/// device changed. A new install that writes before iCloud's first download
/// can only replace a setting the user chose since, which is the newest
/// change anyway.
///
/// The record of the last reconcile (`ledgerKey`, in this app's defaults) is
/// how a change is noticed and dated: any write to a shared setting, from
/// Settings, onboarding or a migration, reads as a change the next time the
/// defaults change, with no setter to remember.
@MainActor
public final class SettingsSync {
    public static let shared = SettingsSync()

    nonisolated static let keyPrefix = "settings.v1."
    nonisolated static let ledgerKey = "settingsSync.ledger"
    /// A local change waits this long for the next before it syncs, so a
    /// slider drag or typing goes up once, when it settles.
    static let settleDelay: Duration = .seconds(1)

    private(set) var started = false
    private var scheduled = false
    private(set) var launchedAt = Date()
    /// iCloud's first download is known to have finished. Proved again on
    /// every launch and account change, never stored: a restore from a
    /// backup brings the app's defaults back, but not what iCloud holds.
    private(set) var cloudSeen = false
    /// The shared settings as last read. Defaults change many times a second
    /// while the iPhone records; only a change to one of these counts.
    private var lastRead: [String: SyncedValue?] = [:]
    private var settling: Task<Void, Never>?
    /// When each change waiting to settle was last seen: it is stamped then,
    /// so a change from another device during the wait still wins if it is
    /// later. Kept in defaults, so a quit during the wait keeps it too.
    nonisolated static let changedAtKey = "settingsSync.changedAt"
    private var changedAt: [String: Date] {
        get { SettingsStore.defaults.dictionary(forKey: Self.changedAtKey) as? [String: Date] ?? [:] }
        set { SettingsStore.defaults.set(newValue.isEmpty ? nil : newValue, forKey: Self.changedAtKey) }
    }

    /// `shared` in the apps; tests make their own.
    init() {}

    /// Call first at launch, before onboarding or anything else reads the
    /// settings. Test mode (`DebugDisableCloudSync` or `DebugDataFolder`)
    /// never starts it, so a test copy neither uploads its settings nor takes
    /// the owner's.
    public func start() {
        for key in SharedSetting.retired { SettingsStore.defaults.removeObject(forKey: key) }
        guard !started, !CloudSync.isDisabledForTests, FileLayout.testDataFolder == nil else { return }
        started = true
        launchedAt = Date()
        let store = NSUbiquitousKeyValueStore.default
        // Observe before synchronize(), so no change from iCloud is missed;
        // the handler runs after start() returns, past the proof below.
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            let reason = note.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
            Task { @MainActor in
                let sync = SettingsSync.shared
                guard sync.iCloudChanged(reason: reason, keys: keys, isStored: { NSUbiquitousKeyValueStore.default.object(forKey: $0) != nil })
                else { return }
                // The first download, or an older build's write, may bring a
                // retired setting's old value; nothing is written before the proof.
                sync.retire()
                sync.reconcile(because: "iCloud change")
            }
        }
        store.synchronize()
        // Proof that iCloud's first download finished: a value iCloud sent
        // (above), or a VoiceiQ value already in the store before this
        // launch's syncs write anything (this one starts first), which a
        // download or an earlier launch left there. Known gap: values this
        // install wrote in an earlier launch that ended before its download
        // count too.
        let voiceIQKeys = [DictionarySync.key, WritingRulesSync.key, WritingRulesSync.legacyKey]
        cloudSeen = store.dictionaryRepresentation.keys.contains { voiceIQKeys.contains($0) || $0.hasPrefix(Self.keyPrefix) }
        retire()
        // Every defaults write, the App Group's included. Writes made in one
        // pass are looked at once, and only a changed shared setting starts a
        // reconcile, so its own writes end there.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            Task { @MainActor in SettingsSync.shared.schedule() }
        }
        reconcile(because: "start")
    }

    /// A change from iCloud (`didChangeExternallyNotification`): whether to
    /// reconcile. `isStored`: the store holds a value for the key now.
    ///
    /// An account change replaced the store with the new account's values,
    /// which may not have downloaded yet: like a launch, only edits made
    /// from then on go up until that account's download is proved, so this
    /// device's older settings never go up over values it has not shown.
    func iCloudChanged(reason: Int?, keys: [String]?, now: Date = Date(), isStored: (String) -> Bool) -> Bool {
        // A failed upload proves nothing about the download.
        guard reason != NSUbiquitousKeyValueStoreQuotaViolationChange else { return false }
        if reason == NSUbiquitousKeyValueStoreAccountChange {
            cloudSeen = false
            launchedAt = now
        }
        // Proof only once a value iCloud sent is readable here: Apple
        // describes the initial-sync reason as a download in progress.
        let first = !cloudSeen && keys?.contains(where: isStored) == true
        if first { cloudSeen = true }
        // Nothing of the new account to take yet: a reconcile now could only send this device's.
        guard reason != NSUbiquitousKeyValueStoreAccountChange else { return first }
        // The first one also lets the settings held back for it go up.
        return first || keys?.contains(where: { $0.hasPrefix(Self.keyPrefix) }) ?? true
    }

    /// Call when the app quits or goes to the background: a change still
    /// settling goes up now instead of at the next launch.
    public func flush() {
        guard started else { return }
        settling?.cancel()
        settling = nil
        reconcile(because: "flush")
        // Local writes reach disk after a short delay; the app may be gone by then.
        NSUbiquitousKeyValueStore.default.synchronize()
    }

    /// Call when the app comes to the front: iOS delivers no change
    /// notifications to a suspended app.
    public func refresh() {
        guard started else { return }
        NSUbiquitousKeyValueStore.default.synchronize()
        reconcile(because: "refresh")
    }

    private func schedule() {
        guard started, !scheduled else { return }
        scheduled = true
        Task { @MainActor in
            scheduled = false
            let now = Self.read()
            guard now != lastRead else { return }
            let seen = Date()
            var pending = changedAt
            for (key, value) in now where lastRead[key].map({ $0 != value }) ?? true {
                pending[key] = seen
            }
            changedAt = pending
            lastRead = now
            settling?.cancel()
            settling = Task { @MainActor in
                try? await Task.sleep(for: Self.settleDelay)
                guard !Task.isCancelled else { return }
                reconcile(because: "local change")
            }
        }
    }

    /// Writes the retired settings `SettingsSyncPlan.retirements` asks for.
    private func retire() {
        let store = NSUbiquitousKeyValueStore.default
        var held: [String: SyncedSetting] = [:]
        for key in SharedSetting.retired {
            held[key] = store.data(forKey: Self.keyPrefix + key).flatMap { try? JSONDecoder().decode(SyncedSetting.self, from: $0) }
        }
        let writes = SettingsSyncPlan.retirements(held: held, keys: SharedSetting.retired, now: Date(), cloudSeen: cloudSeen)
        for (key, setting) in writes {
            if let data = try? JSONEncoder().encode(setting) {
                store.set(data, forKey: Self.keyPrefix + key)
                Log.session.info("settings sync: retired \(key, privacy: .public) in iCloud")
            }
        }
    }

    private static func read() -> [String: SyncedValue?] {
        Dictionary(uniqueKeysWithValues: SharedSetting.here.map { ($0.key, $0.value) })
    }

    private func reconcile(because reason: String) {
        let defaults = SettingsStore.defaults
        let store = NSUbiquitousKeyValueStore.default
        let decoder = JSONDecoder()
        let ledger = defaults.data(forKey: Self.ledgerKey).flatMap { try? decoder.decode([String: SyncedSetting].self, from: $0) }
        var remote: [String: SyncedSetting] = [:]
        for (key, object) in store.dictionaryRepresentation where key.hasPrefix(Self.keyPrefix) {
            if let data = object as? Data, let setting = try? decoder.decode(SyncedSetting.self, from: data) {
                remote[String(key.dropFirst(Self.keyPrefix.count))] = setting
            }
        }
        let current = Self.read()
        let refused = Set(SharedSetting.here.filter { setting in
            remote[setting.key].map { !setting.accepts($0.value) } ?? false
        }.map(\.key))
        let existingInstall = defaults.bool(forKey: "hasCompletedOnboarding") || defaults.bool(forKey: "mobileOnboardingDone")
        let previouslyLocal = lastRead.isEmpty ? Set(SharedSetting.here.filter(\.previouslyLocal).map(\.key)) : []
        let plan = SettingsSyncPlan.make(current: current, ledger: ledger, remote: remote, now: Date(),
                                         existingInstall: existingInstall, cloudSeen: cloudSeen, launchedAt: launchedAt,
                                         changedAt: changedAt, refused: refused, previouslyLocal: previouslyLocal)
        if !changedAt.isEmpty { changedAt = [:] }

        for setting in SharedSetting.here {
            if let value = plan.apply[setting.key] { setting.apply(value) }
        }
        // After the values: a crash in between then reads as a change here
        // and goes up again, instead of undoing the other device's.
        if plan.ledger != ledger, let data = try? JSONEncoder().encode(plan.ledger) {
            defaults.set(data, forKey: Self.ledgerKey)
        }
        lastRead = Self.read()
        for (key, setting) in plan.upload {
            if let data = try? JSONEncoder().encode(setting) { store.set(data, forKey: Self.keyPrefix + key) }
        }
        if !plan.apply.isEmpty || !plan.upload.isEmpty {
            let applied = plan.apply.keys.sorted().joined(separator: ", ")
            let uploaded = plan.upload.keys.sorted().joined(separator: ", ")
            Log.session.info("settings sync (\(reason, privacy: .public)): applied [\(applied, privacy: .public)], uploaded [\(uploaded, privacy: .public)]")
        }
    }
}
