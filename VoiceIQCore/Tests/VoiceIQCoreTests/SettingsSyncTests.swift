import XCTest
@testable import VoiceIQCore

/// Settings sync between devices through iCloud, played out with
/// `SettingsSyncPlan` the way `SettingsSync.reconcile` uses it.
final class SettingsSyncTests: XCTestCase {
    /// One install: its stored shared settings and its record of the last sync.
    private struct Device {
        var settings: [String: SyncedValue?]
        var ledger: [String: SyncedSetting]?
        /// Finished onboarding before the build with settings sync.
        var existingInstall = false
        /// When this launch started the sync.
        var launchedAt: TimeInterval = 0

        init(_ settings: [String: SyncedValue?] = [:], existingInstall: Bool = false) {
            self.settings = Dictionary(uniqueKeysWithValues: SettingsSyncTests.keys.map { ($0, nil) })
            self.settings.merge(settings) { $1 }
            self.existingInstall = existingInstall
        }

        func value(_ key: String) -> SyncedValue? { settings[key] ?? nil }
    }

    private static let keys = ["dictationLanguage", "soundsEnabled", "tidyStyle", "warmWindowSeconds"]

    /// What iCloud holds, shared by every device.
    private var cloud: [String: SyncedSetting] = [:]

    /// `seesCloud: false` is a new install before iCloud's first download. Its
    /// writes still reach iCloud here, the worst case.
    private func sync(_ device: inout Device, at seconds: TimeInterval, seesCloud: Bool = true) {
        let plan = SettingsSyncPlan.make(current: device.settings, ledger: device.ledger, remote: seesCloud ? cloud : [:],
                                         now: Date(timeIntervalSince1970: seconds), existingInstall: device.existingInstall,
                                         cloudSeen: seesCloud, launchedAt: Date(timeIntervalSince1970: device.launchedAt))
        device.ledger = plan.ledger
        for (key, value) in plan.apply { device.settings[key] = value }
        cloud.merge(plan.upload) { $1 }
    }

    func testTheLaterChangeWinsPerSettingAndEditsOfDifferentSettingsBothSurvive() {
        var mac = Device(), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 1)

        // Edited at the same time, each before seeing the other's change.
        mac.settings["dictationLanguage"] = .string("hi")
        phone.settings["soundsEnabled"] = .bool(true)
        sync(&mac, at: 10)
        sync(&phone, at: 11)
        sync(&mac, at: 12)
        for device in [mac, phone] {
            XCTAssertEqual(device.value("dictationLanguage"), .string("hi"))
            XCTAssertEqual(device.value("soundsEnabled"), .bool(true))
        }

        // The same setting on both: the later edit wins, whichever syncs first.
        phone.settings["dictationLanguage"] = .string("ta")
        mac.settings["dictationLanguage"] = .string("fr")
        sync(&mac, at: 21)
        sync(&phone, at: 20)
        sync(&mac, at: 22)
        XCTAssertEqual(mac.value("dictationLanguage"), .string("fr"))
        XCTAssertEqual(phone.value("dictationLanguage"), .string("fr"))
    }

    /// An edit made after seeing another device's change wins even when this
    /// device's clock is behind the other's.
    func testAnEditAfterAnotherDevicesChangeWinsWhenThisClockIsBehind() {
        var mac = Device(), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 1)
        mac.settings["dictationLanguage"] = .string("hi")
        sync(&mac, at: 1_000)
        sync(&phone, at: 50)
        phone.settings["dictationLanguage"] = .string("ta")
        sync(&phone, at: 60)
        sync(&mac, at: 1_010)
        XCTAssertEqual(mac.value("dictationLanguage"), .string("ta"))
    }

    /// A change waiting to settle is stamped when it was made, so a later
    /// change from another device during the wait still wins.
    func testAChangeWaitingToSettleLosesToALaterOneFromAnotherDevice() {
        var mac = Device(), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 1)
        mac.settings["dictationLanguage"] = .string("hi")
        phone.settings["dictationLanguage"] = .string("ta")
        sync(&phone, at: 10.5)
        let plan = SettingsSyncPlan.make(current: mac.settings, ledger: mac.ledger, remote: cloud,
                                         now: Date(timeIntervalSince1970: 11), existingInstall: false, cloudSeen: true,
                                         launchedAt: .distantPast,
                                         changedAt: ["dictationLanguage": Date(timeIntervalSince1970: 10)])
        XCTAssertEqual(plan.apply["dictationLanguage"], .some(.string("ta")))
        XCTAssertTrue(plan.upload.isEmpty)
    }

    /// A setting changed and changed back while settling is still the latest
    /// choice.
    func testAChangeBackWhileSettlingStillBeatsAnEarlierRemoteChange() {
        var mac = Device(["dictationLanguage": .string("en")]), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 1)
        phone.settings["dictationLanguage"] = .string("ta")
        sync(&phone, at: 10.2)
        let plan = SettingsSyncPlan.make(current: mac.settings, ledger: mac.ledger, remote: cloud,
                                         now: Date(timeIntervalSince1970: 11.5), existingInstall: false, cloudSeen: true,
                                         launchedAt: .distantPast,
                                         changedAt: ["dictationLanguage": Date(timeIntervalSince1970: 10.5)])
        XCTAssertTrue(plan.apply.isEmpty)
        XCTAssertEqual(plan.upload["dictationLanguage"]?.value, .string("en"))
    }

    func testRelaunchAfterOnboardingStillRestoresAnUnsetSummaryChoice() {
        let key = "meetingSummaryLength"
        var original = Device([key: .string("short")], existingInstall: true)
        sync(&original, at: 1)
        XCTAssertEqual(cloud[key]?.updatedAt, .distantPast)

        var fresh = Device([key: nil])
        sync(&fresh, at: 2, seesCloud: false)
        XCTAssertEqual(fresh.ledger, [:])
        let launch = Date(timeIntervalSince1970: 3)
        let restart = SettingsSyncPlan.make(current: fresh.settings, ledger: fresh.ledger, remote: [:], now: launch,
                                            existingInstall: true, cloudSeen: false, launchedAt: launch,
                                            previouslyLocal: Set(SharedSetting.mac.filter(\.previouslyLocal).map(\.key)))
        fresh.ledger = restart.ledger
        sync(&fresh, at: 4)
        XCTAssertEqual(fresh.value(key), .string("short"))
    }

    func testUpgradingMacDoesNotReplaceANewerSummaryChoice() {
        let key = "meetingSummaryLength"
        var first = Device([key: .string("detailed")], existingInstall: true)
        sync(&first, at: 1)
        first.settings[key] = .string("short")
        sync(&first, at: 5)
        XCTAssertEqual(cloud[key]?.value, .string("short"))

        var second = Device(existingInstall: true)
        sync(&second, at: 2, seesCloud: false)
        second.settings[key] = .string("detailed")
        let launch = Date(timeIntervalSince1970: 10)
        let migrated = Set(SharedSetting.mac.filter(\.previouslyLocal).map(\.key))
        let edited = Date(timeIntervalSince1970: 8)
        let pending = SettingsSyncPlan.make(current: second.settings, ledger: second.ledger, remote: cloud, now: launch,
                                            existingInstall: true, cloudSeen: true, launchedAt: launch,
                                            changedAt: [key: edited], previouslyLocal: migrated)
        XCTAssertEqual(pending.upload[key], SyncedSetting(value: .string("detailed"), updatedAt: edited))

        let upgrade = SettingsSyncPlan.make(current: second.settings, ledger: second.ledger, remote: [:], now: launch,
                                            existingInstall: true, cloudSeen: false, launchedAt: launch, previouslyLocal: migrated)
        XCTAssertNil(upgrade.upload[key])
        XCTAssertEqual(upgrade.ledger[key]?.updatedAt, .distantPast)
        second.ledger = upgrade.ledger
        sync(&second, at: 11)
        XCTAssertEqual(second.value(key), .string("short"))
        XCTAssertEqual(cloud[key]?.value, .string("short"))

        second.settings[key] = .string("detailed")
        sync(&second, at: 12)
        sync(&first, at: 13)
        XCTAssertEqual(first.value(key), .string("detailed"))
    }

    func testGoingBackToTheDefaultSyncs() {
        var mac = Device(), phone = Device()
        sync(&mac, at: 1)
        mac.settings["tidyStyle"] = .string("verbatim")
        sync(&mac, at: 2)
        sync(&phone, at: 3)
        XCTAssertEqual(phone.value("tidyStyle"), .string("verbatim"))

        mac.settings["tidyStyle"] = .some(nil)
        sync(&mac, at: 4)
        sync(&phone, at: 5)
        XCTAssertNil(phone.value("tidyStyle"))
    }

    /// A reinstalled iPhone starts with nothing stored, and iCloud's values can
    /// arrive after onboarding: what it never set comes back, and a choice
    /// made in onboarding is newer and stays, even if its write reached
    /// iCloud before the download.
    func testAReinstallGetsEverythingBackAndKeepsAChoiceMadeSince() {
        var mac = Device()
        sync(&mac, at: 1)
        mac.settings["dictationLanguage"] = .string("hi")
        mac.settings["tidyStyle"] = .string("verbatim")
        mac.settings["warmWindowSeconds"] = .int(30)
        sync(&mac, at: 5)

        var phone = Device()
        phone.launchedAt = 100
        sync(&phone, at: 100, seesCloud: false)
        XCTAssertNil(phone.value("dictationLanguage"), "nothing restored yet, and nothing unset was written")
        phone.settings["tidyStyle"] = .string("sentences")
        sync(&phone, at: 101, seesCloud: false)
        sync(&phone, at: 102)

        XCTAssertEqual(phone.value("dictationLanguage"), .string("hi"))
        XCTAssertEqual(phone.value("warmWindowSeconds"), .int(30))
        XCTAssertEqual(phone.value("tidyStyle"), .string("sentences"))
        sync(&mac, at: 103)
        XCTAssertEqual(mac.value("tidyStyle"), .string("sentences"))
        XCTAssertEqual(mac.value("dictationLanguage"), .string("hi"))
    }

    /// Updating to the first build with settings sync changes nothing on
    /// either device, set or unset, and the next edit syncs.
    func testUpdatingChangesNothingOnEitherDeviceUntilTheNextEdit() {
        var mac = Device(["dictationLanguage": .string("hi"), "warmWindowSeconds": .int(300)], existingInstall: true)
        var phone = Device(["dictationLanguage": .string("en")], existingInstall: true)
        sync(&mac, at: 1)
        sync(&phone, at: 2)
        sync(&mac, at: 3)
        XCTAssertEqual(mac.value("dictationLanguage"), .string("hi"))
        XCTAssertEqual(phone.value("dictationLanguage"), .string("en"))
        XCTAssertNil(phone.value("warmWindowSeconds"))
        XCTAssertNil(mac.value("tidyStyle"))

        phone.settings["dictationLanguage"] = .string("ta")
        sync(&phone, at: 4)
        sync(&mac, at: 5)
        XCTAssertEqual(mac.value("dictationLanguage"), .string("ta"))
    }

    /// An install updating before iCloud's first download does not upload its
    /// old settings over a newer change iCloud holds, which a reinstall of
    /// the other device would then lose.
    func testAnUpdateBeforeICloudsFirstDownloadKeepsNewerValuesInICloud() {
        var mac = Device(), phone = Device(["dictationLanguage": .string("en")], existingInstall: true)
        sync(&mac, at: 1)
        mac.settings["dictationLanguage"] = .string("hi")
        sync(&mac, at: 2)
        sync(&phone, at: 3, seesCloud: false)
        XCTAssertEqual(cloud["dictationLanguage"]?.value, .string("hi"))
        sync(&phone, at: 4)
        XCTAssertEqual(phone.value("dictationLanguage"), .string("hi"))
    }

    /// After an update, a reinstall gets back what that device had set, even
    /// when a device without it set reconciled first.
    func testAReinstallAfterAnUpdateGetsBackWhatThatDeviceHadSet() {
        var mac = Device(existingInstall: true), phone = Device(["dictationLanguage": .string("hi")], existingInstall: true)
        sync(&mac, at: 1)
        sync(&phone, at: 2)
        sync(&mac, at: 3)
        XCTAssertNil(mac.value("dictationLanguage"), "an update changes nothing")

        var reinstalled = Device()
        sync(&reinstalled, at: 10)
        XCTAssertEqual(reinstalled.value("dictationLanguage"), .string("hi"))
    }

    /// A device restored from a backup comes back with an old record. Before
    /// iCloud's first download it does not upload that record over a newer
    /// value iCloud has not shown yet, and it takes that value afterwards.
    func testARestoredRecordWaitsForICloudsFirstDownload() {
        var mac = Device(), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 1)
        phone.settings["dictationLanguage"] = .string("hi")
        sync(&phone, at: 50)
        let backup = phone
        mac.settings["dictationLanguage"] = .string("ta")
        sync(&mac, at: 60)

        var restored = backup
        restored.launchedAt = 100
        sync(&restored, at: 101, seesCloud: false)
        XCTAssertEqual(cloud["dictationLanguage"]?.value, .string("ta"))
        sync(&restored, at: 102)
        XCTAssertEqual(restored.value("dictationLanguage"), .string("ta"))
    }

    /// A value of a type this build cannot store, from a later build that
    /// changed the setting's type, stays in iCloud: it is not stored or
    /// recorded here, and this device's older value never goes up over it.
    /// An edit made here afterwards is newer and still goes up.
    func testAValueOfAnotherTypeInICloudIsNotOverwrittenByAnOlderValueHere() {
        var mac = Device(["soundsEnabled": .bool(true)])
        sync(&mac, at: 1)
        let later = SyncedSetting(value: .string("strong"), updatedAt: Date(timeIntervalSince1970: 10))
        cloud["soundsEnabled"] = later
        for seconds in [11.0, 12.0] {
            let plan = SettingsSyncPlan.make(current: mac.settings, ledger: mac.ledger, remote: cloud,
                                             now: Date(timeIntervalSince1970: seconds), existingInstall: false,
                                             cloudSeen: true, launchedAt: .distantPast, refused: ["soundsEnabled"])
            XCTAssertTrue(plan.apply.isEmpty)
            XCTAssertTrue(plan.upload.isEmpty, "reconcile at \(seconds)")
            mac.ledger = plan.ledger
        }
        XCTAssertEqual(cloud["soundsEnabled"], later)

        mac.settings["soundsEnabled"] = .bool(false)
        let plan = SettingsSyncPlan.make(current: mac.settings, ledger: mac.ledger, remote: cloud,
                                         now: Date(timeIntervalSince1970: 20), existingInstall: false,
                                         cloudSeen: true, launchedAt: .distantPast, refused: ["soundsEnabled"])
        XCTAssertEqual(plan.upload["soundsEnabled"]?.value, .bool(false))
    }

    /// Switching iCloud accounts starts over as a launch does: until the new
    /// account's values show, this device's settings from before the switch
    /// do not go up, and once one shows they sync as usual.
    @MainActor
    func testAnICloudAccountChangeWaitsForTheNewAccountsDownload() {
        let settingsSync = SettingsSync()
        let key = SettingsSync.keyPrefix + "dictationLanguage"
        XCTAssertTrue(settingsSync.iCloudChanged(reason: NSUbiquitousKeyValueStoreInitialSyncChange, keys: [key], isStored: { _ in true }))
        XCTAssertTrue(settingsSync.cloudSeen)

        var mac = Device(["dictationLanguage": .string("hi")])
        mac.launchedAt = 1
        sync(&mac, at: 2)
        mac.settings["tidyStyle"] = .string("verbatim")
        sync(&mac, at: 3)

        // The new account's store holds none of the old account's values.
        let switched = Date(timeIntervalSince1970: 50)
        XCTAssertFalse(settingsSync.iCloudChanged(reason: NSUbiquitousKeyValueStoreAccountChange, keys: [key], now: switched,
                                                  isStored: { _ in false }), "nothing of the new account to reconcile with")
        XCTAssertFalse(settingsSync.cloudSeen)
        XCTAssertEqual(settingsSync.launchedAt, switched)
        let held = SettingsSyncPlan.make(current: mac.settings, ledger: mac.ledger, remote: [:],
                                         now: Date(timeIntervalSince1970: 51), existingInstall: false,
                                         cloudSeen: settingsSync.cloudSeen, launchedAt: settingsSync.launchedAt)
        XCTAssertTrue(held.upload.isEmpty, "\(held.upload.keys)")

        XCTAssertTrue(settingsSync.iCloudChanged(reason: NSUbiquitousKeyValueStoreServerChange, keys: [key], isStored: { _ in true }))
        XCTAssertTrue(settingsSync.cloudSeen)
    }

    func testSpeechChoicesTravelBothWaysWithoutUploadingFallbacks() throws {
        let settings = SettingsStore()
        let assembly = CloudDictationMode.key(for: .assemblyAI)
        let gemini = CloudDictationMode.key(for: .gemini)
        let keys = ["cloudProvider", "transcriptionSource", assembly, gemini]
        let shared = SharedSetting.both.filter { keys.contains($0.key) }
        let migrated = Set(shared.filter(\.previouslyLocal).map(\.key))
        XCTAssertEqual(migrated, Set(keys))
        let saved = shared.map(\.value)
        defer { for (setting, value) in zip(shared, saved) { setting.apply(value) } }

        let empty = Dictionary(uniqueKeysWithValues: shared.map { ($0.key, SyncedValue?.none) })
        var mac = Device(empty), phone = Device(empty)
        sync(&mac, at: 1)
        sync(&phone, at: 1)
        mac.settings["cloudProvider"] = .string("gemini")
        mac.settings["transcriptionSource"] = .string("onDevice")
        mac.settings[gemini] = .string("live")
        phone.settings[assembly] = .string("standard")
        sync(&mac, at: 2)
        sync(&phone, at: 3)
        sync(&mac, at: 4)
        XCTAssertEqual(mac.value(assembly), .string("standard"))
        for setting in shared { setting.apply(phone.value(setting.key)) }
        XCTAssertEqual(settings.cloudProvider, .gemini)
        XCTAssertEqual(settings.localTranscriptionEnabled, LocalModelSupport.isAvailable)
        XCTAssertEqual(CloudDictationMode.selected(for: .gemini), .live)
        XCTAssertEqual(CloudDictationMode.selected(for: .assemblyAI), .standard)

        let timing = try XCTUnwrap(shared.first { $0.key == assembly })
        timing.apply(.string("futureMode"))
        XCTAssertEqual(CloudDictationMode.selected(for: .assemblyAI), .standard)
        XCTAssertEqual(timing.value, .string("futureMode"))
        let provider = try XCTUnwrap(shared.first { $0.key == "cloudProvider" })
        provider.apply(.string("futureProvider"))
        XCTAssertTrue(settings.speechFallbackNotes.contains { $0.contains("saved provider") })
        XCTAssertEqual(provider.value, .string("futureProvider"))
        let source = try XCTUnwrap(shared.first { $0.key == "transcriptionSource" })
        XCTAssertEqual(source.value, .string("onDevice"))
        source.apply(.string("futureSource"))
        let notes = settings.speechFallbackNotes.joined(separator: " ")
        XCTAssertTrue(notes.contains("saved dictation source"))
        if LocalModelSupport.isAvailable && !KeychainStore.hasModelKey {
            XCTAssertTrue(notes.contains("on-device model"))
            XCTAssertFalse(notes.contains("needs a usable key"))
        }
        XCTAssertEqual(source.value, .string("futureSource"))
    }

    /// A setting this device does not share is never stored here from iCloud.
    func testPerDeviceSettingsAreNeverShared() {
        let shared = Set((SharedSetting.both + SharedSetting.mac + SharedSetting.iPhone).map(\.key))
        let perDevice = ["agentAccessEnabled", "agentAccessRemovedClients", "preferredInputDeviceUID", "microphoneChoice",
                         "dictationTrigger", "hotkeyKey", "pillAnchor", "calendarForMeetings", "screenContextEnabled",
                         "pauseMediaWhileDictating", "meetingMarkdownFolder", "hasCompletedOnboarding",
                         "mobileOnboardingDone", "apiKey", "geminiApiKey", "cleanupSource", "onDeviceSpeechModel",
                         "onDeviceSpeechLanguage", "writingModelOverride", "audioRetentionDays", "transcriptRetentionDays", CloudSync.disabledKey, "DebugDataFolder",
                         SettingsSync.ledgerKey, SettingsSync.changedAtKey]
        XCTAssertTrue(shared.isDisjoint(with: perDevice), "\(shared.intersection(perDevice))")

        let remote = ["agentAccessEnabled": SyncedSetting(value: .bool(true), updatedAt: Date(timeIntervalSince1970: 9)),
                      "apiKey": SyncedSetting(value: .string("ignored"), updatedAt: Date(timeIntervalSince1970: 9)),
                      "geminiApiKey": SyncedSetting(value: .string("ignored"), updatedAt: Date(timeIntervalSince1970: 9))]
        let current = Dictionary(uniqueKeysWithValues: SharedSetting.here.map { ($0.key, SyncedValue?.none) })
        let plan = SettingsSyncPlan.make(current: current, ledger: [:], remote: remote, now: Date(), existingInstall: false,
                                         cloudSeen: true, launchedAt: .distantPast)
        XCTAssertTrue(plan.apply.isEmpty)
        XCTAssertTrue(plan.ledger.isEmpty)
    }

    /// Voice isolation was removed. A device still on an older build that had
    /// it on turns it off once an updated one leaves iCloud holding the
    /// default (`SettingsSyncPlan.retirements`), and does not sync it back on;
    /// an updated device never takes the old value.
    func testARetiredSettingTurnsOffOnAnOlderBuildAndNeverComesBack() {
        let key = SharedSetting.retired[0]
        var olderPhone = Device([key: .bool(true)], existingInstall: true)
        sync(&olderPhone, at: 1)
        XCTAssertEqual(cloud[key]?.value, .bool(true))

        let updated = Dictionary(uniqueKeysWithValues: SharedSetting.here.map { ($0.key, SyncedValue?.none) })
        let plan = SettingsSyncPlan.make(current: updated, ledger: nil, remote: cloud, now: Date(timeIntervalSince1970: 5),
                                         existingInstall: true, cloudSeen: true, launchedAt: .distantPast)
        XCTAssertFalse(plan.apply.keys.contains(key))
        XCTAssertFalse(plan.ledger.keys.contains(key))

        // Before iCloud's first download nothing is written: the write would
        // pass for that download on the next launch.
        let now = Date(timeIntervalSince1970: 10)
        XCTAssertEqual(SettingsSyncPlan.retirements(held: cloud, keys: [key], now: now, cloudSeen: false), [:])
        cloud.merge(SettingsSyncPlan.retirements(held: cloud, keys: [key], now: now, cloudSeen: true)) { $1 }
        XCTAssertEqual(cloud[key], SyncedSetting(value: nil, updatedAt: now))
        // Once iCloud holds the default, it is not written again; a key
        // iCloud never held is written.
        XCTAssertEqual(SettingsSyncPlan.retirements(held: cloud, keys: [key], now: Date(timeIntervalSince1970: 15), cloudSeen: true), [:])
        XCTAssertEqual(SettingsSyncPlan.retirements(held: [:], keys: [key], now: now, cloudSeen: true),
                       [key: SyncedSetting(value: nil, updatedAt: now)])

        // An older device whose clock is ahead still turns it off.
        var aheadPhone = Device([key: .bool(true)], existingInstall: true)
        cloud = [key: SyncedSetting(value: .bool(true), updatedAt: Date(timeIntervalSince1970: 100))]
        aheadPhone.ledger = cloud
        cloud.merge(SettingsSyncPlan.retirements(held: cloud, keys: [key], now: now, cloudSeen: true)) { $1 }
        XCTAssertNil(cloud[key]?.value)
        sync(&aheadPhone, at: 110)
        XCTAssertNil(aheadPhone.value(key))
        XCTAssertNil(cloud[key]?.value)

        sync(&olderPhone, at: 20)
        XCTAssertNil(olderPhone.value(key))
        sync(&olderPhone, at: 30)
        XCTAssertNil(cloud[key]?.value)
    }

    /// What one device uploads reads back the same on the other, and a value
    /// of the wrong type is refused.
    func testEveryKindOfSettingReadsBackAsStored() {
        let samples: [(String, SyncedValue)] = [("soundsEnabled", .bool(true)), ("warmWindowSeconds", .int(30)),
                                                ("soundVolume", .double(0.4)), ("dictationLanguage", .string("hi")),
                                                ("pressReturnApps", .strings(["com.apple.MobileSMS"]))]
        defer { for (key, _) in samples { UserDefaults.standard.removeObject(forKey: key) } }
        for (key, value) in samples {
            let setting = (SharedSetting.both + SharedSetting.mac + SharedSetting.iPhone).first { $0.key == key }!
            XCTAssertTrue(setting.accepts(value), key)
            setting.apply(value)
            XCTAssertEqual(setting.value, value, key)
            setting.apply(nil)
            XCTAssertNil(setting.value, key)
        }
        XCTAssertFalse(SharedSetting.mac.first { $0.key == "soundsEnabled" }!.accepts(.string("yes")))
    }
}
