import XCTest
@testable import VoiceIQCore

/// Scratch, not committed: byAddress over the eval scripts with true speaker
/// labels, with and without the calendar. Any name that is not the voice's
/// own person fails.
final class AddressEvalScratchTests: XCTestCase {
    func testEvalScriptsHaveNoWrongName() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../eval/meetings/scripts")
        for file in ["s1-one-to-one", "s2-three-people", "s3-four-people", "s4-names-unsaid"] {
            let data = try Data(contentsOf: root.appendingPathComponent("\(file).json"))
            let script = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            let owner = script["owner"] as! String
            let turns = script["turns"] as! [[String]]
            let calendar = script["calendar"] as! [String]
            var ids: [String: String] = [owner: MeetingSpeaker.you]
            for turn in turns where ids[turn[0]] == nil { ids[turn[0]] = "s\(ids.count)" }
            let person = Dictionary(uniqueKeysWithValues: ids.map { ($0.value, $0.key) })
            let transcript = turns.enumerated().map { index, turn in
                TranscriptSegment(speaker: ids[turn[0]]!, text: turn[1], chunkIndex: 0, start: Double(index * 6), end: Double(index * 6 + 5))
            }
            // Also each far voice alone with the owner: every one-to-one this script holds.
            var variants: [(String, [TranscriptSegment])] = [("full", transcript)]
            for far in Set(ids.values).subtracting([MeetingSpeaker.you]).sorted() {
                variants.append(("only \(far)", transcript.filter { $0.speaker == MeetingSpeaker.you || $0.speaker == far }))
            }
            for (label, segments) in variants {
                for invited in [calendar, []] {
                    let named = ScreenSpeakerNames.byAddress(nil, transcript: segments, invited: invited)?.speakers ?? [:]
                    print("ADDRESS-EVAL \(file) \(label) calendar=\(!invited.isEmpty): \(named.mapValues(\.name))")
                    for (speaker, match) in named {
                        XCTAssertTrue(ScreenSpeakerNames.sameName(match.name, person[speaker]!),
                                      "\(file) \(label): \(speaker) is \(person[speaker]!), named \(match.name)")
                    }
                }
            }
        }
    }
}
