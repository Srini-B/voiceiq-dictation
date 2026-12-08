import XCTest

/// Smart context's tokenizer table (`tokenizer.hxtk`) is read in place from the App Group, so
/// a damaged one must not make the keyboard read outside it or hand the model an id past its
/// vocabulary (`0026-voiceiq-tokenizer-bounds.patch`).
final class TypingLMTokenizerTests: XCTestCase {
    /// <|pad|> 0, a 1, b 2, ab 3; one merge, a + b.
    private func table() throws -> Data {
        let json: [String: Any] = [
            "model": ["type": "BPE", "vocab": ["<|pad|>": 0, "a": 1, "b": 2, "ab": 3], "merges": ["a b"]],
            "normalizer": ["type": "NFC"],
            "pre_tokenizer": ["type": "Sequence", "pretokenizers": [
                ["type": "Split", "behavior": "Isolated", "invert": false, "pattern": ["Regex": TypingLMTokenizer.pattern]],
                ["type": "ByteLevel", "add_prefix_space": false, "use_regex": false],
            ]],
            "added_tokens": [["id": 0, "content": "<|pad|>"]],
        ]
        return try TypingLMTokenizer.compile(tokenizerJSON: JSONSerialization.data(withJSONObject: json))
    }

    private func u32(_ data: Data, _ at: Int) -> Int {
        Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) })
    }

    private func put(_ value: UInt32, at offset: Int, in data: inout Data) {
        withUnsafeBytes(of: value.littleEndian) { data.replaceSubrange(offset..<offset + 4, with: $0) }
    }

    /// Where the file format puts the parts (the header names their sizes).
    private func layout(_ data: Data) -> (bytesAt: Int, indexAt: Int, mergedAt: Int) {
        let vocab = u32(data, 8), merges = u32(data, 12), blob = u32(data, 16), indexed = u32(data, 20)
        var indexAt = 40 + 4 * 256 + 4 * (vocab + 1) + blob
        indexAt += (4 - indexAt % 4) % 4
        var keysAt = indexAt + 4 * indexed
        keysAt += (8 - keysAt % 8) % 8
        return (40, indexAt, keysAt + 12 * merges)
    }

    func testAnIntactTableEncodes() throws {
        let tokenizer = try XCTUnwrap(TypingLMTokenizer(table: table()))
        XCTAssertEqual(tokenizer.encode("ab"), [3])
        XCTAssertEqual(tokenizer.encode("aab"), [1, 3])
        XCTAssertEqual(tokenizer.encode("ba"), [2, 1])
    }

    func testADamagedTableNeverGivesAnIdPastTheVocabulary() throws {
        let intact = try table()
        let (bytesAt, indexAt, mergedAt) = layout(intact)

        // A merge whose result is past the vocabulary.
        var merged = intact
        put(104, at: mergedAt, in: &merged)
        let mergeIDs = try XCTUnwrap(TypingLMTokenizer(table: merged)).encode("aab")
        XCTAssertTrue(mergeIDs.allSatisfy { $0 >= 0 && $0 < 4 }, "\(mergeIDs)")

        // A byte whose token is past the vocabulary.
        var byte = intact
        put(104, at: bytesAt + 4 * Int(UInt8(ascii: "b")), in: &byte)
        let byteIDs = try XCTUnwrap(TypingLMTokenizer(table: byte)).encode("ba")
        XCTAssertTrue(byteIDs.allSatisfy { $0 >= 0 && $0 < 4 }, "\(byteIDs)")

        // A sorted-index entry far past the vocabulary: its offsets would be read gigabytes
        // past the table (without the patch the test process crashes here).
        var index = intact
        for slot in 0..<3 { put(0xFFFF_FFF0, at: indexAt + 4 * slot, in: &index) }
        let indexIDs = try XCTUnwrap(TypingLMTokenizer(table: index)).encode("ab")
        XCTAssertTrue(indexIDs.allSatisfy { $0 >= 0 && $0 < 4 }, "\(indexIDs)")
    }
}
