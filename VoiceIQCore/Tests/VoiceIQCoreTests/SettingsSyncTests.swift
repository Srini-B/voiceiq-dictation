import XCTest
@testable import VoiceIQCore

/// Settings sync between devices through one iCloud value, played out with
/// `SettingsSyncPlan` the way `SettingsSync.reconcile` uses it.
final class SettingsSyncTests: XCTestCase {
    /// One install: its stored shared settings and its record of the last sync.
    private struct Device {
        var settings: [String: SyncedValue?]
        var ledger: [String: SyncedSetting]?

        init(_ settings: [String: SyncedValue?] = [:], keys: [String] = SettingsSyncTests.keys) {
            self.settings = Dictionary(uniqueKeysWithValues: keys.map { ($0, nil) })
            self.settings.merge(settings) { $1 }
        }

        func value(_ key: String) -> SyncedValue? { settings[key] ?? nil }
    }

    private static let keys = ["dictationLanguage", "voiceIsolation", "transcriptionSource", "writingModelOverride", "audioRetentionDays"]

    /// iCloud's value, shared by every device.
    private var cloud: [String: SyncedSetting]?

    /// `seesCloud: false` is a new install before iCloud's first download,
    /// which also discards what the device writes meanwhile
    /// (`NSUbiquitousKeyValueStoreInitialSyncChange`).
    private func sync(_ device: inout Device, at seconds: TimeInterval, seesCloud: Bool = true) {
        let plan = SettingsSyncPlan.make(current: device.settings, ledger: device.ledger,
                                         remote: seesCloud ? cloud : nil, now: Date(timeIntervalSince1970: seconds))
        device.ledger = plan.ledger
        for (key, value) in plan.apply { device.settings[key] = value }
        if seesCloud, let upload = plan.upload { cloud = upload }
    }

    func testTheLaterChangeWinsPerSettingAndEditsOfDifferentSettingsBothSurvive() {
        var mac = Device(), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 1)

        // Edited at the same time, both before seeing the other's change:
        // iCloud keeps the iPhone's upload, which lacks the Mac's.
        mac.settings["dictationLanguage"] = .string("hi")
        phone.settings["voiceIsolation"] = .bool(true)
        let before = cloud
        sync(&mac, at: 10)
        cloud = before
        sync(&phone, at: 11)
        sync(&mac, at: 12)
        sync(&phone, at: 13)
        for device in [mac, phone] {
            XCTAssertEqual(device.value("dictationLanguage"), .string("hi"))
            XCTAssertEqual(device.value("voiceIsolation"), .bool(true))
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

    func testGoingBackToTheDefaultSyncs() {
        var mac = Device(["writingModelOverride": .string("custom-model")]), phone = Device()
        sync(&mac, at: 1)
        sync(&phone, at: 2)
        XCTAssertEqual(phone.value("writingModelOverride"), .string("custom-model"))

        mac.settings["writingModelOverride"] = .some(nil)
        sync(&mac, at: 3)
        sync(&phone, at: 4)
        XCTAssertNil(phone.value("writingModelOverride"))
    }

    /// A reinstalled iPhone starts with nothing stored, and iCloud's value can
    /// arrive after onboarding: what it never set comes back, and a choice
    /// made in onboarding is newer than iCloud's and stays.
    func testAReinstallGetsEverythingBackAndKeepsAChoiceMadeSince() {
        var mac = Device()
        sync(&mac, at: 1)
        mac.settings["dictationLanguage"] = .string("hi")
        mac.settings["transcriptionSource"] = .string("gemini")
        mac.settings["audioRetentionDays"] = .int(30)
        sync(&mac, at: 5)

        var phone = Device()
        sync(&phone, at: 100, seesCloud: false)
        XCTAssertNil(phone.value("dictationLanguage"), "nothing restored yet, and nothing unset was written")
        phone.settings["transcriptionSource"] = .string("onDevice")
        sync(&phone, at: 101, seesCloud: false)
        sync(&phone, at: 102)

        XCTAssertEqual(phone.value("dictationLanguage"), .string("hi"))
        XCTAssertEqual(phone.value("audioRetentionDays"), .int(30))
        XCTAssertEqual(phone.value("transcriptionSource"), .string("onDevice"))
        sync(&mac, at: 103)
        XCTAssertEqual(mac.value("transcriptionSource"), .string("onDevice"))
    }

    /// Updating to the first build with settings sync changes nothing the
    /// user set on either device: settings set differently on each stay as
    /// they are, settings set on one device only fill in on the other, and
    /// the next edit syncs.
    func testUpdatingKeepsEachDevicesOwnSettingsUntilTheNextEdit() {
        var mac = Device(["dictationLanguage": .string("hi"), "voiceIsolation": .bool(true)])
        var phone = Device(["dictationLanguage": .string("en")])
        sync(&mac, at: 1)
        sync(&phone, at: 2)
        sync(&mac, at: 3)
        XCTAssertEqual(mac.value("dictationLanguage"), .string("hi"))
        XCTAssertEqual(phone.value("dictationLanguage"), .string("en"))
        XCTAssertEqual(phone.value("voiceIsolation"), .bool(true))

        phone.settings["dictationLanguage"] = .string("ta")
        sync(&phone, at: 4)
        sync(&mac, at: 5)
        XCTAssertEqual(mac.value("dictationLanguage"), .string("ta"))
    }

    /// A setting this device does not share (agent access, the microphone)
    /// is never stored here from iCloud, whatever iCloud holds.
    func testPerDeviceSettingsAreNeverShared() {
        let shared = Set((SharedSetting.both + SharedSetting.mac + SharedSetting.iPhone).map(\.key))
        let perDevice = ["agentAccessEnabled", "agentAccessRemovedClients", "preferredInputDeviceUID", "microphoneChoice",
                         "dictationTrigger", "hotkeyKey", "pillAnchor", "calendarForMeetings", "screenContextEnabled",
                         "pauseMediaWhileDictating", "meetingMarkdownFolder", "hasCompletedOnboarding",
                         "mobileOnboardingDone", CloudSync.disabledKey, "DebugDataFolder", SettingsSync.ledgerKey]
        XCTAssertTrue(shared.isDisjoint(with: perDevice), "\(shared.intersection(perDevice))")

        let remote = ["agentAccessEnabled": SyncedSetting(value: .bool(true), updatedAt: Date(timeIntervalSince1970: 9))]
        let current = Dictionary(uniqueKeysWithValues: SharedSetting.here.map { ($0.key, SyncedValue?.none) })
        XCTAssertTrue(SettingsSyncPlan.make(current: current, ledger: [:], remote: remote, now: Date()).apply.isEmpty)
    }

    /// What one device uploads reads back the same on the other: a value
    /// stored as a different type would read as unset there.
    func testEveryKindOfSettingReadsBackAsStored() {
        let samples: [(String, SyncedValue)] = [("voiceIsolation", .bool(true)), ("audioRetentionDays", .int(30)),
                                                ("soundVolume", .double(0.4)), ("dictationLanguage", .string("hi")),
                                                ("pressReturnApps", .strings(["com.apple.MobileSMS"]))]
        defer { for (key, _) in samples { UserDefaults.standard.removeObject(forKey: key) } }
        for (key, value) in samples {
            let setting = (SharedSetting.both + SharedSetting.mac).first { $0.key == key }!
            setting.apply(value)
            XCTAssertEqual(setting.value, value, key)
            setting.apply(nil)
            XCTAssertNil(setting.value, key)
        }
    }
}
