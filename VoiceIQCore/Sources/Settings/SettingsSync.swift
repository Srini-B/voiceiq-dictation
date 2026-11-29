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

    /// Both apps read these.
    static let both: [SharedSetting] = [
        .init(key: "transcriptionSource", kind: .string),
        .init(key: "cleanupSource", kind: .string),
        .init(key: "tidyStyle", kind: .string),
        .init(key: "onDeviceSpeechModel", kind: .string),
        .init(key: "onDeviceSpeechLanguage", kind: .string),
        .init(key: "dictationLanguage", kind: .string),
        .init(key: "writingModelOverride", kind: .string),
        .init(key: "voiceIsolation", kind: .bool),
        .init(key: "audioRetentionDays", kind: .int),
        .init(key: "transcriptRetentionDays", kind: .int),
    ]

    /// Mac preferences. The iPhone keeps them in iCloud for the user's other
    /// Macs and never applies them.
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
    ]

    /// iPhone preferences, the keyboard's switches among them.
    static let iPhone: [SharedSetting] = [
        .init(key: "warmWindowSeconds", kind: .int),
        .init(key: "showsSessionActivity", kind: .bool),
    ] + ["settings.keyboardAutocorrect", "settings.keyboardAutoCapitalization", "experiments.swipeTyping",
         "settings.keyboardHaptics", "settings.keyboardNumberRow", "experiments.typingJournal"]
        .map { SharedSetting(key: $0, kind: .bool, inAppGroup: true) }

    /// The ones this app reads. Everything else stays on each device: the
    /// microphone, the dictation key and shortcuts, the pill's place, anything
    /// that needs a permission here (calendar, screen text, pausing media),
    /// the Markdown folder, agent access, onboarding, AssemblyAI consent
    /// (in the Keychain, #184) and debug switches.
    static var here: [SharedSetting] {
        #if os(macOS)
        both + mac
        #else
        both + iPhone
        #endif
    }

    private var defaults: UserDefaults? {
        inAppGroup ? UserDefaults(suiteName: SharedStore.appGroupID) : SettingsStore.defaults
    }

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
/// what iCloud should hold (nil when it is already right).
struct SettingsSyncPlan: Equatable {
    var ledger: [String: SyncedSetting]
    var apply: [String: SyncedValue?]
    var upload: [String: SyncedSetting]?

    /// - Parameters:
    ///   - current: this app's shared settings as stored now (`SharedSetting.here`).
    ///   - ledger: the record of the last reconcile; nil before the first.
    ///   - remote: iCloud's value; nil while it holds none or has not downloaded yet.
    ///
    /// A value that differs from the record changed here since then and is
    /// stamped `now`. On the first reconcile there is no record: the settings
    /// already stored are an install updating to this build, and they count
    /// as the oldest change, `distantPast`. Per setting the later change wins.
    /// Two equal times are two such settings from before sync, and each device
    /// keeps its own, so updating changes nothing the user set; the next edit
    /// on either device syncs. A setting this device never set takes iCloud's,
    /// which is how a reinstall gets everything back. Unset settings write
    /// nothing, so onboarding's defaults never overwrite a restored value.
    static func make(current: [String: SyncedValue?], ledger: [String: SyncedSetting]?,
                     remote: [String: SyncedSetting]?, now: Date) -> SettingsSyncPlan {
        var local = ledger ?? [:]
        let stamp = ledger == nil ? Date.distantPast : now
        for (key, value) in current {
            let changed = local[key].map { $0.value != value } ?? (value != nil)
            if changed { local[key] = SyncedSetting(value: value, updatedAt: stamp) }
        }

        let remote = remote ?? [:]
        var merged = local, apply: [String: SyncedValue?] = [:], upload = remote
        for (key, theirs) in remote where local[key].map({ theirs.updatedAt > $0.updatedAt }) ?? true {
            merged[key] = theirs
            if let stored = current[key], stored != theirs.value { apply[key] = theirs.value }
        }
        for (key, mine) in local where remote[key].map({ mine.updatedAt > $0.updatedAt }) ?? true {
            upload[key] = mine
        }
        return SettingsSyncPlan(ledger: merged, apply: apply, upload: upload == remote ? nil : upload)
    }
}

/// Keeps the user's settings the same on the Mac and iPhone, and brings them
/// back after a reinstall, through the iCloud key-value store `DictionarySync`
/// uses, as one value, `settings.v1`: each shared setting (`SharedSetting`)
/// with its value and when it changed. Always on: there is no setting. Without
/// an iCloud account the settings stay local, and they sync once there is one.
/// Writing rules and the Dictionary, prioritized words included, have their
/// own values (`WritingRulesSync`, `DictionarySync`).
///
/// The record of the last reconcile (`ledgerKey`, in this app's defaults) is
/// how a change is noticed and dated: any write to a shared setting, from
/// Settings, onboarding or a migration, reads as a change the next time the
/// defaults change, with no setter to remember.
@MainActor
public final class SettingsSync {
    public static let shared = SettingsSync()

    nonisolated static let key = "settings.v1"
    nonisolated static let ledgerKey = "settingsSync.ledger"
    static let maxBytes = 64_000

    private(set) var started = false
    private var scheduled = false

    private init() {}

    /// Call first at launch, before onboarding or anything else reads the
    /// settings. Test mode (`DebugDisableCloudSync` or `DebugDataFolder`)
    /// never starts it, so a test copy neither uploads its settings nor takes
    /// the owner's.
    public func start() {
        guard !started, !CloudSync.isDisabledForTests, FileLayout.testDataFolder == nil else { return }
        started = true
        let store = NSUbiquitousKeyValueStore.default
        NotificationCenter.default.addObserver(
            forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: store, queue: .main
        ) { note in
            let keys = note.userInfo?[NSUbiquitousKeyValueStoreChangedKeysKey] as? [String]
            guard keys?.contains(SettingsSync.key) ?? true else { return }
            Task { @MainActor in SettingsSync.shared.reconcile(because: "iCloud change") }
        }
        // Every defaults write, the App Group's included. Writes made in one
        // pass reconcile once, and a reconcile that changes nothing writes
        // nothing, so its own writes end there.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            Task { @MainActor in SettingsSync.shared.schedule() }
        }
        store.synchronize()
        reconcile(because: "start")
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
            reconcile(because: "local change")
        }
    }

    private func reconcile(because reason: String) {
        let settings = SharedSetting.here
        let defaults = SettingsStore.defaults
        let store = NSUbiquitousKeyValueStore.default
        let decoder = JSONDecoder()
        let ledger = defaults.data(forKey: Self.ledgerKey).flatMap { try? decoder.decode([String: SyncedSetting].self, from: $0) }
        let remote = store.data(forKey: Self.key).flatMap { try? decoder.decode([String: SyncedSetting].self, from: $0) }
        let current = Dictionary(uniqueKeysWithValues: settings.map { ($0.key, $0.value) })
        let plan = SettingsSyncPlan.make(current: current, ledger: ledger, remote: remote, now: Date())

        // The record first: applying posts changes, and the reconcile they
        // start must find these values already recorded.
        if plan.ledger != ledger, let data = try? JSONEncoder().encode(plan.ledger) {
            defaults.set(data, forKey: Self.ledgerKey)
        }
        for setting in settings {
            if let value = plan.apply[setting.key] { setting.apply(value) }
        }
        // On a new install, before iCloud's first download, iCloud drops this
        // write and then sends its own value (`InitialSyncChange`), which the
        // next reconcile merges, so a reinstall never overwrites iCloud.
        if let upload = plan.upload {
            guard let data = try? JSONEncoder().encode(upload), data.count <= Self.maxBytes else {
                Log.session.error("settings sync: too large for iCloud key-value storage, kept on this device")
                return
            }
            store.set(data, forKey: Self.key)
        }
        if !plan.apply.isEmpty || plan.upload != nil {
            let applied = plan.apply.keys.sorted().joined(separator: ", ")
            Log.session.info("settings sync (\(reason, privacy: .public)): applied [\(applied, privacy: .public)]\(plan.upload == nil ? "" : ", uploaded", privacy: .public)")
        }
    }
}
