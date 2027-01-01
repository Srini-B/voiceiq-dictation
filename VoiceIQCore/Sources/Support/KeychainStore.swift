import Combine
import Foundation
import os
import Security
import VoiceIQBridge

/// API-key storage per TN3137: the data-protection keychain when the build
/// carries a provisioning profile (notarized Mac builds, App Store iPhone
/// builds), with a graceful fallback to the login keychain for dev and fork
/// builds that lack it (errSecMissingEntitlement, -34018). Never
/// UserDefaults/JSON (Superwhisper's documented failure).
///
/// The provider keys (AssemblyAI, Gemini) sync between the Mac and iPhone
/// apps through iCloud Keychain: a synchronizable item in `sharedAccessGroup`, which both apps
/// list in `keychain-access-groups`. With iCloud Keychain off the item stays
/// on the device and syncs once it is turned on. The agent access key, test
/// mode's keys and builds with `DebugDisableCloudSync` stay on the device.
public enum KeychainStore {
    /// In test mode (`DebugDataFolder`, docs/DEBUG_LOG.md) VoiceiQ's keys live
    /// under a service named after the test folder, apart from the real ones:
    /// a new folder starts with no keys, and the owner's keys stay untouched.
    private static let service = FileLayout.testDataFolder.map { "io.blue.voiceiq.test:" + $0.path } ?? "io.blue.voiceiq"

    /// `DebugDisableCloudSync` alone gives the keys that would sync a service
    /// of their own, so a key saved during such a run is never moved to
    /// iCloud Keychain afterwards. The agent access key keeps its service.
    private static func keyService(for secret: Secret) -> String {
        secret.syncsAcrossDevices && FileLayout.testDataFolder == nil && CloudSync.isDisabledForTests
            ? "io.blue.voiceiq.sync-off" : service
    }
    private static let legacyService = "com.ammaar.jot"

    /// The access group the Mac and iPhone apps share
    /// (`keychain-access-groups` in App/VoiceIQ-Release.entitlements and
    /// project.yml). iCloud Keychain shows an item to another app only inside
    /// a group both hold. Each app lists its own group first, which stays the
    /// default for the items that don't sync; the synced add names this one.
    static let sharedAccessGroup = "G8K3545FJ2.io.blue.voiceiq.keys"

    /// One keychain item per secret. `rawValue` is the `kSecAttrAccount`.
    public enum Secret: String {
        case assemblyAI = "assemblyai-api-key"
        /// Not "gemini-api-key": `deleteGeminiKey` removes that one, the
        /// key builds before 0.8 kept, at every launch.
        case gemini = "gemini-transcribe-api-key"
        /// The bearer key coding agents send to the local API (`AgentServer`).
        case agentAccess = "agent-access-key"

        var label: String {
            switch self {
            case .assemblyAI: "VoiceiQ — AssemblyAI API key"
            case .gemini: "VoiceiQ — Gemini API key"
            case .agentAccess: "VoiceiQ — coding agent access key"
            }
        }

        /// `object` of `.gtSettingDidChange` when this secret changes.
        public var settingKey: String {
            switch self {
            case .assemblyAI: "apiKey"
            case .gemini: "geminiApiKey"
            case .agentAccess: "agentAccessKey"
            }
        }

        /// Provider keys sync through iCloud Keychain; the agent access key
        /// opens this Mac's local API and means nothing on another device.
        var syncsAcrossDevices: Bool { self != .agentAccess }
    }

    /// Where an item lives, in the order `load` prefers them.
    enum Store: CaseIterable {
        /// Data-protection keychain, synchronizable, in `sharedAccessGroup`.
        case iCloud
        /// Data-protection keychain, this device only.
        case device
        /// The macOS login keychain (dev and fork builds); on iOS the same
        /// keychain as `device`.
        case login
    }

    /// The stores this process reads, writes and deletes for `secret`. Test
    /// mode and `DebugDisableCloudSync` leave out `.iCloud`, so a test run
    /// neither sees the owner's synced key nor saves or removes one.
    static func stores(for secret: Secret) -> [Store] {
        let syncs = secret.syncsAcrossDevices && FileLayout.testDataFolder == nil && !CloudSync.isDisabledForTests
        return syncs ? Store.allCases : [.device, .login]
    }

    /// Accounts of the keys older builds stored for OpenAI, ElevenLabs,
    /// Agent mode's custom provider and TinyFish (Ask Anything's web search).
    static let retiredAccounts = ["openai-api-key", "elevenlabs-api-key", "agent-provider-api-key", "tinyfish-api-key"]

    /// Deletes the retired keys; see `SettingsStore.removeRetiredSettingsOnce`.
    public static func deleteRetiredKeys() {
        for account in retiredAccounts where delete(account: account, service: service, from: [.device, .login]) {
            Log.permissions.info("KeychainStore: deleted retired \(account, privacy: .public)")
        }
    }

    private static func itemQuery(_ store: Store, account: String, service: String = service) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        switch store {
        case .iCloud:
            query[kSecUseDataProtectionKeychain as String] = true
            query[kSecAttrSynchronizable as String] = true
        case .device:
            // Without kSecAttrSynchronizable a query matches only items that
            // stay on the device.
            query[kSecUseDataProtectionKeychain as String] = true
        case .login:
            break
        }
        return query
    }

    // MARK: - Provider keys

    /// The key of the provider this device uses (`SettingsStore.cloudProvider`),
    /// when it may be used here.
    public static func loadAPIKey() -> String? { loadAPIKey(for: SettingsStore().cloudProvider) }

    /// `provider`'s key when VoiceiQ may use it on this device: stored, and
    /// agreed to here (`hasConsent`). Every call to the provider reads the key
    /// through this, so without consent nothing is sent.
    public static func loadAPIKey(for provider: CloudProvider) -> String? {
        hasConsent(for: provider) ? storedAPIKey(for: provider) : nil
    }

    /// The stored key, agreed to on this device or not. Only the key card
    /// reads it, to offer a key that arrived from another device.
    public static func storedAPIKey(for provider: CloudProvider) -> String? { load(provider.secret) }

    /// Whether the provider this device uses has a key in use.
    public static var hasModelKey: Bool { loadAPIKey() != nil }

    /// Whether a `.gtSettingDidChange` with this `object` can change which
    /// key is in use: either provider's key, or the provider choice.
    public static func affectsModelKey(_ object: Any?) -> Bool {
        guard let key = object as? String else { return false }
        return key == SettingsStore.cloudProviderKey || CloudProvider.allCases.contains { $0.secret.settingKey == key }
    }

    /// A saved or newly approved key, or a switch to another provider.
    static var serviceChanges: some Publisher<Notification, Never> {
        let center = NotificationCenter.default
        let switches = center.publisher(for: .gtSettingDidChange)
            .filter { @Sendable in $0.object as? String == SettingsStore.cloudProviderKey }
        // Saving, approving and selecting a key are one user action. Wait for
        // the final choice before retrying a recording with either provider.
        return center.publisher(for: .apiKeySaved).merge(with: switches)
            .debounce(for: .milliseconds(150), scheduler: DispatchQueue.main)
    }

    /// This device's consent marker per provider: a device-only item, so
    /// neither iCloud Keychain nor a backup restored to another phone carries
    /// it. (Defaults are restored from iCloud backup, which would let a
    /// restored phone use a synced key without the sheet.)
    static func consentAccount(_ provider: CloudProvider) -> String {
        // A device using offline speech could already have approved a key for
        // Writer. Require fresh approval before sending new audio from it.
        let defaults = SettingsStore.defaults
        let migrated = defaults.bool(forKey: "requiresPostOfflineConsent") || defaults.object(forKey: "tinyASRDictation") != nil
        return provider.rawValue + (migrated ? "-cloud-audio-v3" : "-cloud-audio-v2")
    }

    /// Legacy choices, keys and old consent markers predate cloud-only retries.
    /// Require fresh device-only approval for each provider, even after sync.
    public static func hasConsent(for provider: CloudProvider) -> Bool {
        if case .found = read(account: consentAccount(provider), service: keyService(for: provider.secret),
                              from: [.device, .login]) { return true }
        return false
    }

    /// A synced key may have disappeared since the approval UI opened.
    /// Posts the key's change, since the usable key changes with it.
    public static func recordConsent(for provider: CloudProvider) {
        guard storedAPIKey(for: provider) != nil else { return }
        let service = keyService(for: provider.secret)
        let account = consentAccount(provider)
        withdrawConsent(for: provider)
        var marker = itemQuery(.device, account: account, service: service)
        marker[kSecAttrLabel as String] = "VoiceiQ — \(provider.displayName) consent on this device"
        marker[kSecValueData as String] = Data("1".utf8)
        marker[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        var status = SecItemAdd(marker as CFDictionary, nil)
        if status == errSecMissingEntitlement {
            // Unsigned builds (Simulator Debug): the plain keychain.
            marker = itemQuery(.login, account: account, service: service)
            marker[kSecValueData as String] = Data("1".utf8)
            status = SecItemAdd(marker as CFDictionary, nil)
        }
        if status != errSecSuccess { Log.permissions.error("KeychainStore: couldn't record \(provider.displayName, privacy: .public) consent (\(status))") }
        let usable = status == errSecSuccess && storedAPIKey(for: provider) != nil
        if !usable { withdrawConsent(for: provider) }
        NotificationCenter.default.post(name: .gtSettingDidChange, object: provider.secret.settingKey)
        if usable { NotificationCenter.default.post(name: .apiKeySaved, object: nil) }
    }

    /// Retire the device-only marker too: resetting preferences must not
    /// reactivate an approval that predated offline dictation.
    static func withdrawPreOfflineConsent(for provider: CloudProvider) {
        delete(account: provider.rawValue + "-cloud-audio-v2", service: keyService(for: provider.secret), from: [.device, .login])
    }

    /// Removing the key, here or on another device, withdraws this device's
    /// consent: a key added later asks again.
    private static func withdrawConsent(for provider: CloudProvider) {
        withdrawPreOfflineConsent(for: provider)
        delete(account: provider.rawValue + "-cloud-audio-v3", service: keyService(for: provider.secret), from: [.device, .login])
    }

    /// Posts `apiKeySaved` on success, so meetings waiting for a key go.
    @discardableResult
    public static func saveAPIKey(_ key: String, for provider: CloudProvider) -> Bool {
        guard save(key, for: provider.secret) else { return false }
        lastSeenKeys.withLock { $0[provider, default: (nil, 0)] = (key, $0[provider, default: (nil, 0)].changes + 1) }
        if provider == .assemblyAI { deleteReplacedKey() }
        NotificationCenter.default.post(name: .apiKeySaved, object: nil)
        return true
    }

    @discardableResult
    public static func deleteAPIKey(for provider: CloudProvider, notify: Bool = false) -> Bool {
        withdrawConsent(for: provider)
        let deleted = delete(provider.secret, notify: notify)
        lastSeenKeys.withLock { $0[provider, default: (nil, 0)] = (nil, $0[provider, default: (nil, 0)].changes + 1) }
        if provider == .assemblyAI { deleteReplacedKey() }
        return deleted
    }

    /// Deletes the Gemini key builds before AssemblyAI stored, here and under
    /// the pre-VoiceiQ service; see `SettingsStore.removeGeminiSettingsOnce`.
    /// Today's Gemini key is another account (`Secret.gemini`).
    public static func deleteGeminiKey() {
        for service in [service, legacyService] where delete(account: "gemini-api-key", service: service, from: [.device, .login]) {
            Log.permissions.info("KeychainStore: deleted the Gemini key")
        }
    }

    // MARK: - iCloud Keychain

    /// `userInfo` key of the `.gtSettingDidChange` posted for a key that
    /// another device saved or removed (true).
    public static let changedOnOtherDevice = "changedOnOtherDevice"

    /// Each provider's key as this process last saved, removed or noticed
    /// it. `changes` counts saves and removals here, so a poll that read the
    /// keychain before one of them drops its stale result.
    private static let lastSeenKeys = OSAllocatedUnfairLock<[CloudProvider: (key: String?, changes: Int)]>(initialState: [:])
    @MainActor private static var syncTimer: DispatchSourceTimer?
    /// Set once a launch found iCloud Keychain usable and moved (or dropped)
    /// the device key; later launches skip the move.
    static let movedToICloudKey = "keychainKeyMovedToICloud"
    /// A device key that lost to a different synced key, kept on this device
    /// only so it can be recovered (Keychain Access on the Mac).
    static let replacedAccount = "assemblyai-api-key.before-sync"

    /// Call once at launch. Moves an AssemblyAI key earlier builds kept on
    /// this device into iCloud Keychain, then checks every 15 seconds, off the
    /// main thread, for a provider key another device saved, changed or
    /// removed: iCloud Keychain tells the app nothing, so screens that show
    /// the key would otherwise wait for a relaunch. Builds without any profile
    /// (dev and fork builds) skip both; a build with a profile but not the
    /// group retries the move at each launch and polls the device keys.
    @MainActor
    public static func followSyncedKey() {
        guard syncTimer == nil, stores(for: .assemblyAI).contains(.iCloud) else { return }
        guard read(account: Secret.assemblyAI.rawValue, service: service, from: [.iCloud]) != .failed(errSecMissingEntitlement) else {
            Log.permissions.info("KeychainStore: no keychain group for iCloud Keychain in this build; the keys stay on this device")
            return
        }
        if !UserDefaults.standard.bool(forKey: movedToICloudKey), moveDeviceKeyToICloud() {
            UserDefaults.standard.set(true, forKey: movedToICloudKey)
        }
        for provider in CloudProvider.allCases {
            let key: String?
            switch read(account: provider.secret.rawValue, service: service, from: stores(for: provider.secret)) {
            case .found(let found): key = found
            // Removed on another device while this app was closed.
            case .absent: key = nil; withdrawConsent(for: provider)
            case .failed: key = nil
            }
            lastSeenKeys.withLock { $0[provider, default: (nil, 0)].key = key }
        }
        let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
        timer.schedule(deadline: .now() + 15, repeating: 15, leeway: .seconds(5))
        // @Sendable: otherwise the handler inherits this function's main-actor
        // isolation, and Swift 6 traps when it runs on the utility queue.
        timer.setEventHandler { @Sendable in CloudProvider.allCases.forEach(noticeSyncedChange) }
        timer.resume()
        syncTimer = timer
    }

    /// Posts `.gtSettingDidChange` (the provider's key, `changedOnOtherDevice`),
    /// and `apiKeySaved` for a new key, on the main queue when the stored key
    /// differs from the one this process last saw. A read that fails (a
    /// locked keychain, say) changes nothing.
    public static func noticeSyncedChange(_ provider: CloudProvider) {
        let changesBefore = lastSeenKeys.withLock { $0[provider]?.changes ?? 0 }
        let key: String?
        switch read(account: provider.secret.rawValue, service: service, from: stores(for: provider.secret)) {
        case .found(let found): key = found
        case .absent: key = nil
        case .failed: return
        }
        let changed = lastSeenKeys.withLock { seen in
            let held = seen[provider, default: (nil, 0)]
            guard held.changes == changesBefore, held.key != key else { return false }
            seen[provider] = (key, held.changes)
            return true
        }
        guard changed else { return }
        Log.permissions.info("KeychainStore: \(provider.displayName, privacy: .public) key \(key == nil ? "removed" : "saved", privacy: .public) on another device")
        if key == nil { withdrawConsent(for: provider) }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .gtSettingDidChange, object: provider.secret.settingKey,
                                            userInfo: [changedOnOtherDevice: true])
            if key != nil { NotificationCenter.default.post(name: .apiKeySaved, object: nil) }
        }
    }

    /// Moves the key builds before 0.8 saved on this device only into iCloud
    /// Keychain. When iCloud Keychain already holds a key, that one is kept
    /// and this device's copy, if different, goes to `replacedAccount`; when
    /// two devices move at the same moment, iCloud Keychain keeps one of the
    /// two. Either way both devices end up with one key. The device copy is
    /// deleted only once the key is in iCloud Keychain. Returns whether
    /// iCloud Keychain was usable, which ends the move for good.
    @discardableResult
    static func moveDeviceKeyToICloud() -> Bool {
        let account = Secret.assemblyAI.rawValue
        let synced = read(account: account, service: service, from: [.iCloud])
        let local: String
        switch read(account: account, service: service, from: [.device, .login]) {
        case .found(let key): local = key
        // Locked (before the first unlock, or a locked login keychain):
        // try again at the next launch.
        case .failed: return false
        case .absent:
            if case .failed = synced { return false }
            return true
        }
        switch synced {
        case .failed(let status):
            Log.permissions.error("KeychainStore: iCloud Keychain unreadable (\(status)); the key stays on this device")
            return false
        case .absent:
            let status = add(local, for: .assemblyAI, to: .iCloud)
            guard status == errSecSuccess else {
                Log.permissions.error("KeychainStore: couldn't move the AssemblyAI key to iCloud Keychain (\(status))")
                return false
            }
            Log.permissions.info("KeychainStore: moved the AssemblyAI key to iCloud Keychain")
        case .found(let key) where key != local:
            var backup = itemQuery(.device, account: replacedAccount)
            backup[kSecAttrLabel as String] = "VoiceiQ — AssemblyAI API key replaced by the synced one"
            backup[kSecValueData as String] = Data(local.utf8)
            backup[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            _ = SecItemDelete(itemQuery(.device, account: replacedAccount) as CFDictionary)
            let status = SecItemAdd(backup as CFDictionary, nil)
            guard status == errSecSuccess else {
                Log.permissions.error("KeychainStore: couldn't keep this device's different AssemblyAI key (\(status)); left it in place")
                return false
            }
            Log.permissions.info("KeychainStore: iCloud Keychain holds a different AssemblyAI key; kept this device's as \(replacedAccount, privacy: .public)")
        case .found:
            Log.permissions.info("KeychainStore: iCloud Keychain already holds this AssemblyAI key")
        }
        delete(account: account, service: service, from: [.device, .login])
        return true
    }

    /// The kept key goes once the user saves or removes a key themselves.
    private static func deleteReplacedKey() {
        guard stores(for: .assemblyAI).contains(.iCloud) else { return }
        _ = SecItemDelete(itemQuery(.device, account: replacedAccount) as CFDictionary)
    }

    // MARK: - Coding agent access

    public static func loadAgentAccessKey() -> String? { load(.agentAccess) }

    @discardableResult
    public static func saveAgentAccessKey(_ key: String) -> Bool { save(key, for: .agentAccess) }

    // MARK: - Generic

    private static func load(_ secret: Secret) -> String? {
        if case .found(let key) = read(account: secret.rawValue, service: keyService(for: secret), from: stores(for: secret)) { return key }
        return nil
    }

    enum Read: Equatable {
        case found(String)
        /// Every store answered "no such item", or that this build can't use it.
        case absent
        case failed(OSStatus)
    }

    /// The first store holding the item, in order.
    static func read(account: String, service: String = service, from stores: [Store]) -> Read {
        var failure: OSStatus?
        for store in stores {
            var query = itemQuery(store, account: account, service: service)
            query[kSecReturnData as String] = true
            query[kSecMatchLimit as String] = kSecMatchLimitOne
            var item: CFTypeRef?
            let status = SecItemCopyMatching(query as CFDictionary, &item)
            if status == errSecSuccess, let data = item as? Data, let key = String(data: data, encoding: .utf8) {
                DebugLog.registerSecret(key)
                return .found(key)
            }
            if status != errSecItemNotFound, status != errSecMissingEntitlement || stores.count == 1 {
                failure = failure ?? status
            }
        }
        return failure.map(Read.failed) ?? .absent
    }

    private static func save(_ key: String, for secret: Secret) -> Bool {
        DebugLog.registerSecret(key)
        let stores = stores(for: secret)
        let service = keyService(for: secret)
        // A synced key is changed in place: a delete then a failed add would
        // remove it from every device.
        if stores.contains(.iCloud) {
            let status = SecItemUpdate(itemQuery(.iCloud, account: secret.rawValue, service: service) as CFDictionary,
                                       [kSecValueData as String: Data(key.utf8)] as CFDictionary)
            if status == errSecSuccess {
                delete(account: secret.rawValue, service: service, from: [.device, .login])
                Log.permissions.info("KeychainStore: \(secret.rawValue, privacy: .public) updated (iCloud keychain)")
                NotificationCenter.default.post(name: .gtSettingDidChange, object: secret.settingKey)
                return true
            }
            if status != errSecItemNotFound, status != errSecMissingEntitlement {
                Log.permissions.error("KeychainStore: update failed (\(status))")
                return false
            }
        }
        delete(account: secret.rawValue, service: service, from: stores)
        for store in stores {
            let status = add(key, for: secret, to: store, service: service)
            if status == errSecSuccess {
                Log.permissions.info("KeychainStore: \(secret.rawValue, privacy: .public) saved (\(String(describing: store), privacy: .public) keychain)")
                NotificationCenter.default.post(name: .gtSettingDidChange, object: secret.settingKey)
                return true
            }
            if status != errSecMissingEntitlement {
                Log.permissions.error("KeychainStore: save failed (\(status))")
                return false
            }
            // -34018: the build lacks the entitlement this store needs (the
            // shared group, or any profile at all): try the next one.
            Log.permissions.notice("KeychainStore: \(String(describing: store), privacy: .public) keychain unavailable (-34018)")
        }
        return false
    }

    private static func add(_ key: String, for secret: Secret, to store: Store, service: String = service) -> OSStatus {
        var attributes = itemQuery(store, account: secret.rawValue, service: service)
        attributes[kSecAttrLabel as String] = secret.label
        attributes[kSecValueData as String] = Data(key.utf8)
        switch store {
        case .iCloud:
            attributes[kSecAttrAccessGroup as String] = sharedAccessGroup
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        case .device:
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        case .login:
            break
        }
        return SecItemAdd(attributes as CFDictionary, nil)
    }

    private static func delete(_ secret: Secret, notify: Bool) -> Bool {
        let deleted = delete(account: secret.rawValue, service: keyService(for: secret), from: stores(for: secret))
        // Consent was withdrawn even if the synced key was already gone.
        if notify {
            NotificationCenter.default.post(name: .gtSettingDidChange, object: secret.settingKey)
        }
        return deleted
    }

    /// Deleting from `.iCloud` deletes the key on every device.
    @discardableResult
    private static func delete(account: String, service: String, from stores: [Store]) -> Bool {
        var deleted = false
        for store in stores {
            let status = SecItemDelete(itemQuery(store, account: account, service: service) as CFDictionary)
            deleted = deleted || status == errSecSuccess
        }
        return deleted
    }

    #if os(macOS)
    /// Dev bootstrap: if ~/.config/voiceiq/apikey.dev (AssemblyAI) or
    /// gemini-apikey.dev exists, migrate its contents into the Keychain and
    /// DELETE the file. Lets contributors and test mode seed a key without
    /// any UI, without leaving plaintext behind.
    public static func migrateDevKeyFileIfPresent() {
        for (file, provider) in [("apikey.dev", CloudProvider.assemblyAI), ("gemini-apikey.dev", .gemini)] {
            let fileURL = FileManager.default.homeDirectoryForCurrentUser
                .appendingPathComponent(".config/voiceiq/\(file)")
            guard let raw = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }
            let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if saveAPIKey(key, for: provider) {
                try? FileManager.default.removeItem(at: fileURL)
                Log.permissions.info("KeychainStore: migrated \(file, privacy: .public) into Keychain (file deleted)")
            }
        }
    }
    #endif
}
