#if os(macOS) && arch(arm64)
import SwiftUI
import XCTest
@testable import VoiceIQCore

final class SpeechSourceSectionTests: XCTestCase {
    @MainActor
    func testDictationLabelFollowsProviderWithoutReopeningSettings() throws {
        let settings = SettingsStore()
        defer {
            for key in ["cloudProvider", "transcriptionSource"] {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        settings.setCloudProvider(.assemblyAI)
        UserDefaults.standard.set("onDevice", forKey: "transcriptionSource")
        _ = NSApplication.shared
        let host = NSHostingView(rootView: VStack {
            SpeechSourceSection(device: "Mac") { Text($0) }
        })
        host.frame = NSRect(x: 0, y: 0, width: 700, height: 1500)

        func pickers(in view: NSView) -> [NSSegmentedControl] {
            if let picker = view as? NSSegmentedControl { return [picker] }
            return view.subviews.flatMap { pickers(in: $0) }
        }

        func labels() -> [String] {
            host.layoutSubtreeIfNeeded()
            return pickers(in: host).compactMap { picker in
                guard picker.segmentCount == 2, picker.label(forSegment: 0) == "AssemblyAI" else { return nil }
                return picker.label(forSegment: picker.selectedSegment)
            }
        }

        XCTAssertEqual(labels(), ["AssemblyAI"])
        for provider in [CloudProvider.gemini, .assemblyAI] {
            settings.setCloudProvider(provider)
            let deadline = Date().addingTimeInterval(2)
            while labels() != [provider.displayName], Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            XCTAssertEqual(labels(), [provider.displayName])
            XCTAssertFalse(pickers(in: host).contains { picker in
                (0..<picker.segmentCount).contains { picker.label(forSegment: $0) == "On device" }
            })
        }
    }
}
#endif
