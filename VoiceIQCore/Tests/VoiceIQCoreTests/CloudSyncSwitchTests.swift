import XCTest
@testable import VoiceIQCore

@MainActor
final class CloudSyncSwitchTests: XCTestCase {
    /// The key-value syncs need no entitlement to start, so without the switch
    /// they would start here and push the Dictionary, writing rules and meeting
    /// folders. The CloudKit syncs (meetings, History) check the switch first
    /// too, but in `swift test` they also stop at the missing entitlement.
    func testNothingSyncsWhileTheTestSwitchIsSet() {
        let saved = CloudSync.isDisabledForTests
        CloudSync.isDisabledForTests = true
        defer { CloudSync.isDisabledForTests = saved }

        DictionarySync.shared.start()
        WritingRulesSync.shared.start()
        MeetingFolderSync.shared.start()
        SettingsSync.shared.start()

        XCTAssertFalse(DictionarySync.shared.started)
        XCTAssertFalse(WritingRulesSync.shared.started)
        XCTAssertFalse(MeetingFolderSync.shared.started)
        XCTAssertFalse(SettingsSync.shared.started)
    }

    /// A test copy with only its own data folder must not take the owner's
    /// settings from iCloud or upload its fresh ones over them.
    func testSettingsDoNotSyncWithATestDataFolder() {
        let savedSwitch = CloudSync.isDisabledForTests, savedFolder = FileLayout.testDataFolder
        defer { CloudSync.isDisabledForTests = savedSwitch; FileLayout.testDataFolder = savedFolder }
        CloudSync.isDisabledForTests = false
        FileLayout.testDataFolder = URL(fileURLWithPath: "/tmp/probe-data")

        SettingsSync.shared.start()

        XCTAssertFalse(SettingsSync.shared.started)
    }

    /// Only the AssemblyAI key of a real run goes to iCloud Keychain. A test
    /// run must neither upload its key nor delete the owner's synced one.
    func testOnlyTheRealAssemblyAIKeySyncsThroughICloudKeychain() {
        let savedSwitch = CloudSync.isDisabledForTests, savedFolder = FileLayout.testDataFolder
        defer { CloudSync.isDisabledForTests = savedSwitch; FileLayout.testDataFolder = savedFolder }
        CloudSync.isDisabledForTests = false
        FileLayout.testDataFolder = nil

        XCTAssertTrue(KeychainStore.stores(for: .assemblyAI).contains(.iCloud))
        XCTAssertFalse(KeychainStore.stores(for: .agentAccess).contains(.iCloud))

        FileLayout.testDataFolder = URL(fileURLWithPath: "/tmp/probe-data")
        XCTAssertFalse(KeychainStore.stores(for: .assemblyAI).contains(.iCloud))

        FileLayout.testDataFolder = nil
        CloudSync.isDisabledForTests = true
        XCTAssertFalse(KeychainStore.stores(for: .assemblyAI).contains(.iCloud))
    }

    #if os(macOS)
    /// A test run must not edit the real ~/.claude.json, Codex or Amp configs:
    /// either test default turns the writes off.
    func testTestModeTurnsOffAgentConfigWrites() {
        let savedSwitch = CloudSync.isDisabledForTests, savedFolder = FileLayout.testDataFolder
        defer { CloudSync.isDisabledForTests = savedSwitch; FileLayout.testDataFolder = savedFolder }
        CloudSync.isDisabledForTests = false
        FileLayout.testDataFolder = nil
        XCTAssertTrue(AgentServer.writesAgentConfigs)

        FileLayout.testDataFolder = URL(fileURLWithPath: "/tmp/probe-data")
        XCTAssertFalse(AgentServer.writesAgentConfigs)

        FileLayout.testDataFolder = nil
        CloudSync.isDisabledForTests = true
        XCTAssertFalse(AgentServer.writesAgentConfigs)
    }
    #endif

    /// iCloud Keychain shares the key only inside a group both apps hold;
    /// each app's own group must stay first, the default for other items.
    func testBothAppsHoldTheSharedKeychainGroupAfterTheirOwn() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for (file, own) in [("App/VoiceIQ-Release.entitlements", "G8K3545FJ2.io.blue.voiceiq"),
                            ("iOS/App/VoiceIQiOS.entitlements", "G8K3545FJ2.io.blue.voiceiq.ios")] {
            let data = try Data(contentsOf: root.appendingPathComponent(file))
            let plist = try XCTUnwrap(PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
            XCTAssertEqual(plist["keychain-access-groups"] as? [String], [own, KeychainStore.sharedAccessGroup], file)
        }
        // xcodegen rewrites the iOS file from project.yml at build time.
        let project = try String(contentsOf: root.appendingPathComponent("project.yml"), encoding: .utf8)
        XCTAssertTrue(project.contains("keychain-access-groups: [G8K3545FJ2.io.blue.voiceiq.ios, \(KeychainStore.sharedAccessGroup)]"))
    }
}
