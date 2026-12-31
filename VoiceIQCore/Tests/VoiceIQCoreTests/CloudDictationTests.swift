import XCTest
import AVFoundation
import VoiceIQBridge
import VoiceIQSpeech
import Combine
@testable import VoiceIQCore

final class CloudDictationTests: XCTestCase {
    private let service = CloudTranscriptionService(clients: .keyless)

    override func setUp() {
        UserDefaults.standard.removeObject(forKey: "dictionaryEntries")
        UserDefaults.standard.removeObject(forKey: "cleanupSource")
        UserDefaults.standard.removeObject(forKey: "outputScript")
        for key in ["dictationLanguage", "transcriptionSource", "cloudProvider", "geminiDictationMode"] {
            UserDefaults.standard.removeObject(forKey: key)
        }
        UserDefaults.standard.removeObject(forKey: "tidyStyle")
        UserDefaults.standard.removeObject(forKey: "screenContextEnabled")
    }

    override func tearDown() { setUp() }

    func testCloudRetryKeepsItsRouteAfterSelectingBilingualTinyASR() throws {
        let meta = SessionMeta(id: UUID(), startedAt: Date(), status: .recorded)
        let previous = UserDefaults.standard.data(forKey: TinyASRChoice.key)
        defer { UserDefaults.standard.set(previous, forKey: TinyASRChoice.key) }
        var choice = TinyASRChoice(packName: "en-ru-uk.tzf.gz", language: "en", live: true)
        choice.choose("ta", enabled: true)
        UserDefaults.standard.set(try JSONEncoder().encode(choice), forKey: TinyASRChoice.key)
        SettingsStore().setOutputScript(.roman)
        XCTAssertEqual(DictationContext().outputScript, .roman)
        XCTAssertNil(meta.retryContext.tinyASR)
    }

    func testCancelledTinyASRFinalizationStopsBeforeDecoding() async throws {
        let stream = TinyASRStream(choice: TinyASRChoice(packName: "missing", live: true))
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await stream.result()
        }
        do {
            _ = try await task.value
            XCTFail("Cancelled stream returned a transcript")
        } catch is CancellationError {}
    }

    func testLocalChoiceSurvivesRecoveryWithoutCloudFallback() async throws {
        let choice = TinyASRChoice(packName: "missing.tzf.gz", language: "en", live: true)
        var meta = SessionMeta(id: UUID(), startedAt: Date(), status: .recorded)
        meta.tinyASR = choice
        let recovered = try JSONDecoder().decode(SessionMeta.self, from: JSONEncoder().encode(meta))
        let context = recovered.retryContext
        let live = try XCTUnwrap(service.listen(context: context))
        XCTAssertNil(live.upload)
        do {
            _ = try await service.transcribe(audioURL: URL(fileURLWithPath: "/missing"), durationSeconds: 3,
                                             context: context, live: live, onHeard: nil)
            XCTFail("Missing pack must block transcription")
        } catch let error as TranscriptionError {
            XCTAssertEqual(error, TinyASR.unavailable)
        }
    }

    func testTinyASRCatalogAndSpacing() throws {
        XCTAssertEqual(TinyASRPack.packs.count, 38)
        for pack in TinyASRPack.packs {
            XCTAssertEqual(pack.manifest.files.count, 4)
            XCTAssertTrue(pack.manifest.files.allSatisfy { $0.downloadURL != nil && $0.sha256.count == 64 })
        }
        let json = #"[{"text":"One","start":0,"end":1},{"text":"!","start":1,"end":1,"join":true},{"text":"\n\n","start":1,"end":1,"join":true},{"text":"Two","start":2,"end":3}]"#
        XCTAssertEqual(TinyASR.text(try JSONDecoder().decode([TinyASR.Word].self, from: Data(json.utf8))), "One!\n\nTwo")
    }

    func testTinyASRLanguageSelection() throws {
        var choice = TinyASRChoice(packName: "en-ru-uk.tzf.gz", language: "en", live: true, meetings: true)
        choice.choose("ta", enabled: true)
        XCTAssertTrue(choice.switches)
        XCTAssertEqual(choice.downloads, ["en": "en-ru-uk.tzf.gz", "ta": "ta-te-kn-ml.tzf.gz"])
        let saved = try JSONDecoder().decode(TinyASRChoice.self, from: JSONEncoder().encode(choice))
        XCTAssertEqual(saved, choice)
        choice.choose("en", enabled: false)
        XCTAssertFalse(choice.detectsLanguage)
        XCTAssertEqual(choice.language, "ta")
        XCTAssertEqual(choice.packName, "ta-te-kn-ml.tzf.gz")
        choice.choose("ta", enabled: false)
        XCTAssertEqual(choice.selectedLanguages, ["ta": "ta-te-kn-ml.tzf.gz"])
    }

    /// Public FLEURS validation clips in both orders, separated by one second.
    func testTinyASRLanguageSwitching() async throws {
        guard let path = ProcessInfo.processInfo.environment["TINYASR_BILINGUAL"] else { throw XCTSkip("No bilingual fixtures requested") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileLayout.overrideRoot = root
        defer { FileLayout.overrideRoot = nil; try? FileManager.default.removeItem(at: root) }
        var choice = TinyASRChoice(packName: "en-ru-uk.tzf.gz", language: "en", live: true)
        choice.choose("ta", enabled: true)
        for pack in TinyASRPack.packs where choice.selectedLanguages.values.contains(pack.name) {
            try await LocalModelInstaller.install(pack.manifest) { _ in }
        }
        let bilingual = URL(fileURLWithPath: path)
        let mic = try TrackAudio(url: bilingual.appendingPathComponent("test-mixedET.wav"))
        let system = try TrackAudio(url: bilingual.appendingPathComponent("test-mixedTE.wav"))
        let tamil = try system.samples(0...5).map { Float($0) / 32768 }
        for live in [false, true] {
            for switching in [false, true] {
                var auto = choice
                auto.switching = switching
                let router = try TinyASR.Router(choice: auto, live: live)
                let window = (live ? 4 : 30) * 16_000
                var opening = [Float](repeating: 0, count: window)
                opening[20] = 0.6
                var received = [Float]()
                func collect(_: TinyASRPack, _: String, chunk: [Float], position: Int) {
                    XCTAssertEqual(position, received.count)
                    received += chunk
                }
                try router.append(opening, output: collect)
                try router.append(tamil, finish: true, output: collect)
                XCTAssertEqual(router.language, "ta")
                XCTAssertTrue(received == opening + tamil)
            }
        }
        // A quiet headset must still switch languages independently of a loud far side.
        let quiet = root.appendingPathComponent("quiet.caf")
        try FarSideSpeakers.writeMix(duration: mic.duration, samples: { range in
            try mic.samples(range).map { $0 / 40 }
        }, to: quiet)
        let call = CallAudio(mic: try TrackAudio(url: quiet), system: system, micIsEchoFree: true, detectedCall: true)
        XCTAssertTrue(call.isOnline)
        let worker = MeetingTranscriber(client: CloudClients.keyless.gemini, diarizeFarSide: { _ in
            LocalMeetingResult(words: [], segments: [])
        })
        let cache = root.appendingPathComponent(MeetingTranscriber.farSpeakersCacheName)
        try JSONEncoder().encode(LocalMeetingResult(words: [], segments: [])).write(to: cache)
        let words = try await worker.localWords(choice, audio: call, folder: root)
        XCTAssertTrue(words.contains { $0.start < 7 && $0.speaker == MeetingSpeaker.you && $0.text.contains("satellite") })
        XCTAssertTrue(words.contains { $0.start > 7 && $0.speaker == MeetingSpeaker.you && $0.text.contains("இந்திய") })
        XCTAssertTrue(words.contains { $0.start < 7 && $0.speaker != MeetingSpeaker.you && $0.text.contains("இந்திய") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache.path))
        for (file, first, second) in [("test-mixedET.wav", "satellite", "இந்திய"), ("test-mixedTE.wav", "இந்திய", "satellite")] {
            let url = URL(fileURLWithPath: path).appendingPathComponent(file)
            let recording = try TinyASR.recording(url, choice: choice)
            XCTAssertEqual(recording.language, "mul")
            let before = try XCTUnwrap(recording.words.first { $0.text.contains(first) })
            let after = try XCTUnwrap(recording.words.first { $0.text.contains(second) })
            XCTAssertLessThan(before.end, 7)
            XCTAssertGreaterThan(after.start, 7)
            XCTAssertLessThan(after.end, 14)
            let live = TinyASRStream(choice: choice)
            let audio = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 997))
            while audio.framePosition < audio.length {
                let start = Int(audio.framePosition)
                try audio.read(into: buffer)
                // A steady 100 Hz hum at about -60 dBFS, including in the gap.
                let samples = UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength))
                live.append(samples.enumerated().map { index, sample in
                    let hum = 46 * sin(Double(start + index) * .pi / 80)
                    return Int16(clamping: Int(sample) + Int(hum))
                })
            }
            let result = try await live.result()
            XCTAssertEqual(result.language, "mul")
            let a = try XCTUnwrap(result.text.range(of: first))
            let b = try XCTUnwrap(result.text.range(of: second))
            XCTAssertLessThan(a.lowerBound, b.lowerBound)
        }
    }

    /// Opt in with the public 16 kHz jfk.wav sample. Regular CI never downloads models.
    func testTinyASROfflineSample() async throws {
        guard let path = ProcessInfo.processInfo.environment["TINYASR_SAMPLE"] else { throw XCTSkip("No sample requested") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        FileLayout.overrideRoot = root
        defer { FileLayout.overrideRoot = nil; try? FileManager.default.removeItem(at: root) }
        var context = DictationContext()
        let choice = TinyASRChoice(packName: "fr-de.tzf.gz", live: true)
        context.tinyASR = choice
        let manifest = try XCTUnwrap(choice.pack).manifest
        try await LocalModelInstaller.install(manifest) { _ in }
        let english = TinyASRChoice(packName: "en-ru-uk.tzf.gz", language: "en", live: false)
        try await LocalModelInstaller.install(try XCTUnwrap(english.pack).manifest) { _ in }
        // A quiet 200 ms ending must reach the recognizer even when TinyLID
        // cannot classify it, including across the four-second live boundary.
        for leading in [0, 62_400] {
            let router = try TinyASR.Router(choice: choice, live: true)
            let ending = [Float](repeating: 0.0001, count: 3_200)
            let samples = [Float](repeating: 0, count: leading) + ending
            var delivered = [Float]()
            func collect(_: TinyASRPack, _: String, chunk: [Float], position: Int) {
                XCTAssertEqual(position, delivered.count)
                delivered += chunk
            }
            try router.append(Array(samples.prefix(64_000)), output: collect)
            try router.append(Array(samples.dropFirst(64_000)), finish: true, output: collect)
            XCTAssertEqual(Array(delivered.suffix(ending.count)), ending)
        }
        let url = URL(fileURLWithPath: path)
        XCTAssertEqual(try TinyASR.recording(url, choice: english).language, "en")
        let result = try await service.transcribe(audioURL: url, durationSeconds: 11, context: context)
        XCTAssertTrue(result.rawTranscript.contains("country"))
        XCTAssertEqual(result.language, "en")
        XCTAssertNotNil(result.notice)
        let audio = try AVAudioFile(forReading: url, commonFormat: .pcmFormatInt16, interleaved: true)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 1600))
        let live = try XCTUnwrap(service.listen(context: context))
        while audio.framePosition < audio.length {
            try audio.read(into: buffer)
            live.append(Array(UnsafeBufferPointer(start: buffer.int16ChannelData![0], count: Int(buffer.frameLength))))
        }
        let text = try await XCTUnwrap(live.stream).finish(timeout: 10)
        XCTAssertTrue(text.contains("country"))
        try LocalModelInstaller.removeAll(manifest)
        XCTAssertFalse(choice.ready)
        XCTAssertTrue(english.ready)
    }

    func testDictationKeepsBothDictionaryFormsOnlyWhenHeardTogether() async throws {
        for (from, to, raw, expected) in [
            ("Nathan", "Nitin", "Nathan called Nitin.", "Nathan called Nitin."),
            ("Nathan", "Nitin", "Nitin called Nathan twice.", "Nitin called Nathan twice."),
            ("Nathan", "Nitin", "Nathan called Nathan.", "Nitin called Nitin."),
            ("Nathan", "Nitin", "Call Nitin.", "Call Nitin."),
            ("flour", "flower", "Compare flour and flower.", "Compare flour and flower."),
            ("Stacy", "Stacey", "Ask Stacy and Stacey.", "Ask Stacy and Stacey."),
            ("Slack", "Stack", "Use Stack, then Slack.", "Use Stack, then Slack."),
            ("C++", "C#", "Compare C++ and C#.", "Compare C++ and C#."),
            ("ice cream", "I scream", "Compare ice cream and I scream.", "Compare ice cream and I scream."),
            ("New York", "York", "Visit New York and York.", "Visit New York and York."),
            ("New York", "York", "Visit New York twice.", "Visit York twice."),
            ("cat", "dog", "The dogwood has a cat.", "The dogwood has a dog."),
            ("cooper netties", "Kubernetes", "Deploy cooper netties.", "Deploy Kubernetes."),
            ("brb", "be right back", "Say brb.", "Say be right back."),
            ("github", "GitHub", "Use github and GitHub.", "Use GitHub and GitHub.")
        ] {
            DictionaryStore().save([DictionaryEntry(term: to, misspellings: [from])])
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            input.language = "en"
            let local = try await service.write(input, context: DictationContext(), onHeard: { draft in
                XCTAssertEqual(draft, expected, raw)
            }) { _ in nil }
            XCTAssertEqual(local.cleanedTranscript, expected, raw)
            let smart = try CloudTranscriptionService.smartResult(
                .init(text: raw, words: [], model: "smart", audioSeconds: 4, language: "en"),
                context: DictationContext(), replacements: DictionaryStore().replacementRules())
            XCTAssertEqual(smart.cleanedTranscript, expected, raw)
            guard raw == expected else { continue }
            for provider in CloudProvider.allCases {
                SettingsStore().setCloudProvider(provider)
                for answer in [raw, raw.replacingOccurrences(of: from, with: to), raw.replacingOccurrences(of: to, with: from)] {
                    let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                        { _, _, _ in (answer, .sameLine) }
                    }
                    XCTAssertEqual(result.cleanedTranscript, expected, answer)
                    if answer == raw { XCTAssertNil(result.notice, raw) }
                }
            }
        }
    }

    func testMixedFormsAllowWriterCleanupAndFieldRestarts() async throws {
        for (from, to, before, raw, answer) in [
            ("Nathan", "Nitin", "Ask Nathan", "Ask Nathan and Nitin.", "and Nitin."),
            ("Nathan", "Nitin", "", "Ask Nathan, I mean Nitin to join.", "Ask Nitin to join."),
            ("the", "thee", "", "We went to the, the office with thee.", "We went to the office with thee."),
            ("Nathan", "Nitin", "", "Call Nathan, no wait, call Nitin.", "Call Nitin."),
            ("Easel", "Ezhil", "", "Hi Easel, ask Ezhil.", "Hi Easel, ask Ezhil."),
            ("Nathan", "Nitin", "", "Um, Nathan called Nitin.", "Nathan called Nitin."),
            ("flour", "flower", "", "flour and flower", "Flour and flower."),
            ("flour", "flower", "Email Priya.", "Ask Priya, I mean Arun to compare flour and flower.", "Ask Arun to compare flour and flower."),
            ("Hanna", "Hannah", "", "Ask Hanna and Hannah with two Ns without the H.", "Ask Hanna and Hanna.")
        ] {
            DictionaryStore().save([DictionaryEntry(term: to, misspellings: [from])])
            let field = FocusedFieldCapture()
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            input.language = "en"
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, deadline in
                    XCTAssertNotEqual(deadline, 8, raw)
                    return (answer, .sameLine)
                }
            }
            XCTAssertEqual(result.cleanedTranscript, answer, raw)
            XCTAssertNil(result.notice, raw)
        }

        DictionaryStore().save([DictionaryEntry(term: "David", misspellings: ["Dave"]),
                                DictionaryEntry(term: "Nitin", misspellings: ["Nathan"])])
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Ask Dave", after: ""))
        let raw = "Ask Dave about Nathan and Nitin."
        var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        input.language = "en"
        let fallback = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("about Nitin and Nitin.", .sameLine) }
        }
        XCTAssertEqual(fallback.cleanedTranscript, "about Nathan and Nitin.")
    }

    func testMixedFormsDoNotTreatRepeatedNamesAsStutters() async throws {
        DictionaryStore().add(term: "Nitin", misspelling: "Nathan")
        let raw = "Nathan, Nathan called Nitin."
        var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        input.language = "en"
        let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
            { _, _, _ in ("Nathan called Nitin.", .sameLine) }
        }
        XCTAssertEqual(result.cleanedTranscript, raw)
        XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
    }

    func testMixedFormsAllowLongerShortcutAndOmitConflictingHint() async throws {
        DictionaryStore().save([DictionaryEntry(term: "York", misspellings: ["New York"]),
                                DictionaryEntry(term: "NYC", misspellings: ["New York City"])])
        let raw = "Visit New York, York, and New York City."
        let expected = "Visit New York, York, and NYC."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        let result = try await service.write(input, context: DictationContext(), onHeard: { draft in
            XCTAssertEqual(draft, expected)
        }) { _ in
            { prompt, _, _ in
                XCTAssertFalse(prompt.contains(#""New York" means "York""#))
                XCTAssertTrue(prompt.contains(#""New York City" means "NYC""#))
                return (raw, .sameLine)
            }
        }
        XCTAssertEqual(result.cleanedTranscript, expected)
        XCTAssertNil(result.notice)
        let expanded = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
            { _, _, _ in (expected, .sameLine) }
        }
        XCTAssertEqual(expanded.cleanedTranscript, expected)
        XCTAssertNil(expanded.notice)
        let smart = try CloudTranscriptionService.smartResult(
            .init(text: raw, words: [], model: "smart", audioSeconds: 4),
            context: DictationContext(), replacements: DictionaryStore().replacementRules())
        XCTAssertEqual(smart.cleanedTranscript, expected)
    }

    func testMixedFormsKeepCasingRulesAndUnrelatedShortcuts() async throws {
        DictionaryStore().save([DictionaryEntry(term: "GitHub", misspellings: ["git hub", "github"]),
                                DictionaryEntry(term: "be right back", misspellings: ["brb"])])
        let raw = "Use git hub and github, then say brb."
        let expected = "Use git hub and GitHub, then say be right back."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        let result = try await service.write(input, context: DictationContext(), onHeard: { draft in
            XCTAssertEqual(draft, expected)
        }) { _ in { _, _, _ in (raw, .sameLine) } }
        XCTAssertEqual(result.cleanedTranscript, expected)
        XCTAssertNil(result.notice)
    }

    func testMixedFormsProtectOnlyContainedMatches() async throws {
        DictionaryStore().save([DictionaryEntry(term: "I scream", misspellings: ["ice cream"]),
                                DictionaryEntry(term: "crème", misspellings: ["cream"])])
        let raw = "Compare ice cream and I scream, then add cream."
        let expected = "Compare ice cream and I scream, then add crème."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        let result = try await service.write(input, context: DictationContext(), onHeard: { draft in
            XCTAssertEqual(draft, expected)
        }) { _ in
            { prompt, _, _ in
                XCTAssertFalse(prompt.contains(#""cream" means "crème""#))
                return (raw, .sameLine)
            }
        }
        XCTAssertEqual(result.cleanedTranscript, expected)
        XCTAssertNil(result.notice)
        let local = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in nil }
        XCTAssertEqual(local.cleanedTranscript, expected)
        let expanded = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
            { _, _, _ in (expected, .sameLine) }
        }
        XCTAssertEqual(expanded.cleanedTranscript, expected)
        XCTAssertNil(expanded.notice)
        let corrupted = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
            { _, _, _ in ("Compare ice crème and I scream, then add crème.", .sameLine) }
        }
        XCTAssertEqual(corrupted.cleanedTranscript, expected)
        XCTAssertEqual(corrupted.notice, CloudTranscriptionService.changedNotice)
        let smart = try CloudTranscriptionService.smartResult(
            .init(text: raw, words: [], model: "smart", audioSeconds: 4),
            context: DictationContext(), replacements: DictionaryStore().replacementRules())
        XCTAssertEqual(smart.cleanedTranscript, expected)
    }

    func testMixedFormsPreventPartialOverlap() async throws {
        DictionaryStore().save([DictionaryEntry(term: "I scream", misspellings: ["ice cream"]),
                                DictionaryEntry(term: "gelato", misspellings: ["cream cone"])])
        let raw = "Compare ice cream cone and I scream."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        let result = try await service.write(input, context: DictationContext(), onHeard: { draft in
            XCTAssertEqual(draft, raw)
        }) { _ in
            { prompt, _, _ in
                XCTAssertFalse(prompt.contains(#""cream cone" means "gelato""#))
                return (raw, .sameLine)
            }
        }
        XCTAssertEqual(result.cleanedTranscript, raw)
        XCTAssertNil(result.notice)
    }

    func testMixedFormsRetractionsAndTransliterationCollisions() async throws {
        let settings = SettingsStore()
        settings.setCloudProvider(.assemblyAI)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "ta" }))
        for (from, to, script, raw, answer) in [
            ("Nathan", "Nitin", OutputScript.native, "Nathan-ஐ அழை, இல்லை, Nitin-ஐ அழை.", "Nitin-ஐ அழை."),
            ("Nathan", "Nitin", .native, "Nathan-ஐ அழை, இல்லை, Nitin-ஐ அழை.  ", "Nitin-ஐ அழை."),
            ("Nathan", "Nitin", .native, "\nNathan-ஐ அழை, இல்லை, Nitin-ஐ அழை.\n", "Nitin-ஐ அழை."),
            ("Nathan", "Nitin", .native, "Nathan, no wait, Nitin நாளை வருவார்.", "Nitin நாளை வருவார்."),
            ("கல்", "kal", .roman, "கல் மற்றும் kal.", "kal matrum kal."),
            ("நதன்", "Nathan", .roman, "நதன் மற்றும் Nathan.", "Nathan matrum Nathan.")
        ] {
            settings.setOutputScript(script)
            DictionaryStore().save([DictionaryEntry(term: to, misspellings: [from])])
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "standard")
            input.language = "ta"
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (answer, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, answer)
            XCTAssertNil(result.notice)
        }
    }

    func testMixedFormsInNativeAndRomanScripts() async throws {
        let settings = SettingsStore()
        settings.setCloudProvider(.assemblyAI)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "ta" }))
        DictionaryStore().add(term: "கல்", misspelling: "கண்")
        let raw = "கண் மற்றும் கல்."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "standard")
        for script in [OutputScript.native, .roman] {
            settings.setOutputScript(script)
            let answer = script == .native ? raw : "kan matrum kal."
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (answer, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, answer)
            XCTAssertNil(result.notice)
        }
    }

    func testMixedFormsAllowRomanSurroundingsButNotSwappedNames() async throws {
        let settings = SettingsStore()
        settings.setCloudProvider(.assemblyAI)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "ta" }))
        settings.setOutputScript(.roman)
        DictionaryStore().add(term: "Nitin", misspelling: "Nathan")
        let raw = "Nathan மற்றும் Nitin."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "standard")
        for (answer, expected) in [("Nathan matrum Nitin.", "Nathan matrum Nitin."), ("Nitin matrum Nathan.", raw)] {
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (answer, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, expected)
            if answer == expected { XCTAssertNil(result.notice) }
        }
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Nathan", after: ""))
        let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("matrum Nathan.", .sameLine) }
        }
        XCTAssertEqual(result.cleanedTranscript, "மற்றும் Nitin.")
        settings.setTidyStyle(.sentences)
        let phrase = "Nathan and Nitin நாளை."
        let sentence = TranscriptionResult(rawTranscript: phrase, cleanedTranscript: phrase, modelID: "standard")
        let suffix = try await service.write(sentence, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("and Nathan naalai.", .sameLine) }
        }
        XCTAssertEqual(suffix.cleanedTranscript, "and Nitin நாளை.")
        settings.setTidyStyle(.lists)
        let list = "Nathan மற்றும் Nitin. நாளை வா."
        let items = TranscriptionResult(rawTranscript: list, cleanedTranscript: list, modelID: "standard")
        let fallback = try await service.write(items, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("matrum Nathan. Naalai vaa.", .sameLine) }
        }
        XCTAssertFalse(fallback.cleanedTranscript.contains("Nathan"))
        XCTAssertTrue(fallback.cleanedTranscript.contains("மற்றும் Nitin"))
        XCTAssertTrue(fallback.cleanedTranscript.contains("நாளை வா"))

        settings.setTidyStyle(.sentences)
        DictionaryStore().add(term: "David", misspelling: "Dave")
        let existing = FocusedFieldCapture()
        existing.set(nil, surroundingText: SurroundingText(before: "Ask Dave", after: ""))
        let restart = "Ask Dave about Nathan and Nitin நாளை."
        let repeated = TranscriptionResult(rawTranscript: restart, cleanedTranscript: restart, modelID: "standard")
        let continuation = try await service.write(repeated, context: DictationContext(focusedField: existing), onHeard: nil) { _ in
            { _, _, _ in ("about Nitin and Nitin naalai.", .sameLine) }
        }
        XCTAssertEqual(continuation.cleanedTranscript, "about Nathan and Nitin நாளை.")
    }

    func testWriterConfirmsDictionaryNamesAtSentenceStartsAndAfterTitles() async throws {
        let field = FocusedFieldCapture()
        for before in ["", "Email Stacy."] {
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            for (term, raw, edit, allowed) in [
                ("Stacey", "Stacy called.", "Stacey called.", true),
                ("Stacey", "Call Stacy. Stacy is late.", "Call Stacey. Stacey is late.", true),
                ("Geoff", "Call Dr. Jeff tomorrow.", "Call Dr. Geoff tomorrow.", true),
                ("Geoff", "Call Dr Jeff tomorrow.", "Call Dr Geoff tomorrow.", true),
                ("Phil", "Feel free to call.", "Phil free to call.", false),
                ("Marc", "Mark the invoice paid.", "Marc the invoice paid.", false),
                ("Stacey", "Stacy called.", "Staci called.", false)
            ] {
                DictionaryStore().save([])
                DictionaryStore().add(term: term)
                var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
                input.language = "en"
                let context = DictationContext(focusedField: field)
                let result = try await service.write(input, context: context, onHeard: nil) { _ in
                    { _, _, _ in (edit, .sameLine) }
                }
                XCTAssertEqual(result.cleanedTranscript, allowed ? edit : raw, "\(before) → \(edit)")
                if allowed { XCTAssertNil(result.notice, "\(before) → \(edit)") }
                if raw == "Stacy called." || raw.contains("Dr") {
                    let local = try await service.write(input, context: context, onHeard: nil) { _ in nil }
                    XCTAssertEqual(local.cleanedTranscript, raw)
                }
            }
        }
    }

    func testWrappedExplicitSpellingMatchesLocalFieldFallback() async throws {
        DictionaryStore().add(term: "David", misspelling: "Dave")
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Email Dave first.", after: ""))
        let raw = "Don't email Dave until I approve."
        let expected = "Don't email David until I approve."
        var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        input.language = "en"
        for edit in ["  \(expected)  ", "CLEAN: \(expected)", "CLEAN: Don't email Maya until I approve."] {
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (edit, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, expected, edit)
            XCTAssertEqual(result.notice == nil, edit.contains(expected), edit)
        }
    }

    func testContinuousSpeechAndPacedTranscripts() async throws {
        let paced = "Do not deploy the build until the tests pass. Send me the results first."
        for raw in ["Do not deploy the build until the tests pass send me the results first.",
                    "Do not deploy the build. Until the tests pass. Send me the results first.", paced] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            for provider in CloudProvider.allCases {
                SettingsStore().setCloudProvider(provider)
                let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                    { prompt, _, _ in
                        XCTAssertTrue(prompt.contains(paced))
                        return (raw, .sameLine)
                    }
                }
                XCTAssertNil(result.notice)
                XCTAssertEqual(result.rawTranscript, raw)
                XCTAssertEqual(result.cleanedTranscript, paced)
            }
            let local = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in nil }
            XCTAssertEqual(local.cleanedTranscript, paced)
            let smart = try CloudTranscriptionService.smartResult(
                .init(text: raw, words: [], model: "smart", audioSeconds: 4), context: DictationContext(), replacements: [])
            XCTAssertEqual(smart.cleanedTranscript, paced)
            XCTAssertEqual(smart.rawTranscript, raw)
        }
    }

    func testWriterCannotSubstituteAnswerOrCompleteDictation() async throws {
        let pairs = [
            ("Delete the file.", "Delete the database."),
            ("Deploy the staging branch.", "Deploy the production branch."),
            ("Thanks. Delete the file.", "Thanks. Deploy the file."),
            ("What is the capital of France?", "The capital of France is Paris?"),
            ("Explain quantum gravity.", "Quantum gravity is a field of physics."),
            ("Thanks. Delete the file.", "Thanks. All set."),
            ("Thanks. Delete the file.", "Thanks. Got it."),
            ("Let Priya know.", "Let Maya know."),
            ("Walk the first thousand yards.", "Walk the first thousand boxes."),
            ("Run the linter, wait, run the tests.", "Run the tests."),
            ("Send the invoice, wait, send the report.", "Send the report."),
            ("Thanks. Pay the invoice.", "Thanks. Paid the invoice."),
            ("Thanks. Pay Priya fifty dollars.", "Thanks. Paid Priya $50."),
            ("OK, pay the invoice.", "OK, paid the invoice."),
            ("Thanks. Delete the file.", "Thanks. Deleting the file."),
            ("OK, deploy the build.", "OK, deploying the build."),
            ("Thanks. Run the tests.", "Thanks. Running the tests."),
            ("Run the tests.", "Run the tests. ✅"),
            ("C#", "C."),
            ("Use F# for this module.", "Use F for this module."),
            ("Use C for this module.", "Use C# for this module."),
            ("Post in #channel.", "Post in channel."),
            ("Use C++ for this module.", "Use C for this module.")
        ]
        for before in ["", "Start here."] {
            let field = FocusedFieldCapture()
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            for (raw, edit) in pairs {
                var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
                input.language = "en"
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                    { _, _, _ in (edit, .sameLine) }
                }
                XCTAssertEqual(result.cleanedTranscript, raw == "C#" ? "C#." : raw, "\(before) → \(edit)")
                XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice, "\(before) → \(edit)")
            }
        }
    }

    func testUnchangedContinuationAfterVerbDoesNotWarn() async throws {
        let raw = "the invoice to Priya."
        var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        input.language = "en"
        for before in ["", "Please send", "I need to check", "We should build", "Did you call", "Let's meet"] {
            let field = FocusedFieldCapture()
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            for edit in [raw, "The invoice to Priya."] {
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                    { _, _, _ in (edit, .sameLine) }
                }
                XCTAssertNil(result.notice, "\(before) → \(edit)")
                XCTAssertEqual(result.cleanedTranscript.lowercased(), raw.lowercased())
            }
        }
    }

    func testLocalFallbackRendersSpokenBreaksButKeepsLineItems() async throws {
        for (raw, expected) in [
            ("Dear team comma the release is ready period new paragraph please test it today exclamation mark",
             "Dear team, the release is ready.\n\nPlease test it today!"),
            ("During the grace period new line items are frozen.", "During the grace period new line items are frozen."),
            ("We need a grace period new line workers can use.", "We need a grace period new line workers can use.")
        ] {
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            input.language = "en"
            let local = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in nil }
            XCTAssertEqual(local.cleanedTranscript, expected)
            let rejected = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in ("All done.", .sameLine) }
            }
            XCTAssertEqual(rejected.cleanedTranscript, expected)
            XCTAssertEqual(rejected.notice, CloudTranscriptionService.changedNotice)
        }
    }

    func testRejectedWriterCannotSupplyWordsToLocalCorrection() async throws {
        let raw = "Call Priya, no wait, call Arun. Do not deploy."
        var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        input.language = "en"
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Call", after: ""))
        let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("Call Maya. Deployment completed.", .sameLine) }
        }
        XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
        XCTAssertEqual(result.cleanedTranscript, "Arun. Do not deploy.")
    }

    func testContinuousSpeechDeclinesInstructionAndSpellingChanges() async throws {
        let cases = [
            ("Priya sent the note. Now send it when ready.", ["Priya got the note. Sent it when ready."]),
            ("Ask Maya, wait, ask Sara to call her manager.", ["Ask Sara to call her manager."]),
            ("Call Priya, no wait, call Arun at noon. Review the second half.", ["Call Arun at noon. Review the second 0.5."]),
            ("Call Priya, no wait, call Arun. We visited Half Moon Bay.", ["Call Arun. We visited 0.5 Moon Bay."]),
            ("Call Priya, no wait, call Arun. Visit the French Quarter.", ["Call Arun. Visit the French 0.25."]),
            ("Order one to two dozen rolls.", ["Order 1 to 24 rolls."]),
            ("Send me this invoice", ["Send him this invoice", "Send this invoice"]),
            ("Forward her that report", ["Forward him that report", "Forward that report"]),
            ("Send me $50", ["Send him $50"]), ("Copy us these notes", ["Copy them these notes"]),
            ("Send d’Angelo the invoice", ["Send the invoice"]), ("Forward de Silva the report", ["Forward the report"]),
            ("Thanks. Submit the form", ["Thanks. I submitted the form"]),
            ("OK, fix the bug", ["OK, I fixed the bug"]), ("First, push the branch", ["First, I pushed the branch"]),
            ("Thanks. Upload the report", ["Thanks. Happy to help"]),
            ("Delete the file.", ["Delete the file. Finished.", "Delete the file. Happy to help.", "Delete the file. I deleted it."]),
            ("Ask Sara, without the H, to join", ["Ask Sarah, without the H, to join"]),
            ("Ask Smyth, with a Y, to join", ["Ask Smith, with a Y, to join"]),
            ("Walk the first thousand inches", ["Walk the first thousand yards", "Walk the first thousand steps", "Walk the first thousand boxes"]),
            ("The first thousand inches.", ["The first thousand yards.", "The first thousand steps.", "The first thousand boxes."]),
            ("Sara, spelled S A R A, is here.", ["Sarah, spelled S A R A, is here."]),
            ("OK fix the bug", ["OK I fixed the bug"])
        ]
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Send", after: ""))
        let restart = "Send Priya the invoice."
        let input = TranscriptionResult(rawTranscript: restart, cleanedTranscript: restart, modelID: "live")
        for answer in [restart, "Priya the invoice."] {
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (answer, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, "Priya the invoice.")
            XCTAssertEqual(result.modelID, input.modelID)
            XCTAssertNil(result.notice)
        }
        for before in ["", "I spoke to Priya.", "Send"] {
            field.set(nil, surroundingText: SurroundingText(before: before, after: " Next item."))
            let rows = before == "Send" ? [("Send Priya the invoice.", ["Send Maya the invoice.", "Maya the invoice."])] : cases
            for (raw, edits) in rows {
                let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
                for edit in edits {
                    let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                        { _, _, _ in (edit, .sameLine) }
                    }
                    XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice, edit)
                    if before == "Send" { XCTAssertEqual(result.cleanedTranscript, "Priya the invoice.") }
                    else { XCTAssertNotEqual(result.cleanedTranscript, edit, raw) }
                }
            }
        }
    }

    func testContinuousSpeechMarkedCorrectionsKeepOnlyTheExactReplacement() async throws {
        SettingsStore().setDictationLanguage(.english)
        let field = FocusedFieldCapture()
        let rows = [
            ("", "Let's meet on Tuesday at three, no wait, Wednesday at four.", "Let's meet on Wednesday at 4.",
             ["Let's meet on Tuesday at 4.", "Let's meet on Wednesday at 3.", "Let's meet on Wednesday at 4 PM."]),
            ("", "Send the invoice to Deepak, no wait, send it to Divya, and copy the finance team.", "Send the invoice to Divya and copy the finance team.",
             ["Send the invoice to Deepak and copy the finance team.", "Send the invoice to Divya.", "Sent the invoice to Divya and copy the finance team."]),
            ("Raghav is on call this week.", "Ask Raghav, wait, ask Imran to look at the pager alert.", "Ask Imran to look at the pager alert.",
             ["Ask Raghav to look at the pager alert.", "Ask Imran to close the pager alert.", "Asked Imran to look at the pager alert."]),
            ("", "Tell Maya, wait, tell Sara to keep the draft.", "Tell Sara to keep the draft.", ["Tell Sara to delete the draft."])
        ]
        for (before, raw, valid, changes) in rows {
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            for edit in [valid] + changes {
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                    { _, _, _ in (edit, .sameLine) }
                }
                XCTAssertEqual(result.cleanedTranscript, edit == valid ? valid : raw, edit)
                XCTAssertEqual(result.modelID.contains("/writing-rules"), edit == valid, edit)
            }
        }
        for raw in ["Ask Maya wait ask Sara to join.", "Ask Maya, wait, tell Sara to join.", "Ask Maya, wait, Sara to join.",
                    "Ask Maya, ask Sara to join.", "Ask Maya to join.", "Ask Maya, wait, ask Maya to join."] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in ("Ask Sara to join.", .sameLine) }
            }
            XCTAssertEqual(result.modelID, input.modelID, raw)
        }
    }

    func testContinuousSpeechScopeRetractionKeepsTheInstruction() async throws {
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Start with the API tests.", after: ""))
        for marker in ["no wait", "I mean", "scratch that", "actually", "sorry"] {
            let raw = "Then run the linter on the whole repo, \(marker), only on the changed files."
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            let valid = "Then run the linter only on the changed files."
            for edit in [valid, "Then run the linter on the changed files.", "Then run the tests only on the changed files.",
                         "Then I ran the linter only on the changed files.", "Then run the linter only on the staged files."] {
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                    { _, _, _ in (edit, .sameLine) }
                }
                XCTAssertEqual(result.cleanedTranscript, edit == valid ? valid : raw, edit)
                XCTAssertEqual(result.notice == nil, edit == valid, edit)
            }
        }
    }

    func testContinuousSpeechBoundedReplacements() async throws {
        // Provider text, equivalent writer output, then independent mutations.
        // These exercise the service, including its actual fallback, not a parser.
        var cases: [(String, String, [String])] = [
            ("Call Priya, no wait, call Arun. We need a grace period new line items are separate.",
             "Call Arun. We need a grace period new line items are separate.", ["Call Arun. We need a grace.\nItems are separate."]),
            ("Call Priya, no wait, call Arun. Ask Gram to join.", "Call Arun. Ask Gram to join.", ["Call Arun. Ask G to join."]),
            ("Ask Priya, I mean Friday.", "Ask Priya, I mean Friday.", ["Ask Friday."]),
            ("Call Priya, no wait, call Arun. Set the ratio at a quarter to one.", "Call Arun. Set the ratio at a quarter to one.", ["Call Arun. Set the ratio at 12:45."]),
            ("Meet at 17:00. Review the video.", "Meet at 17:00. Review the video.", ["Meet at 5 PM. Review the video.", "Meet at 5 AM. Review the video."]),
            ("Call Priya, no wait, call Arun. Call Jan 15 times.", "Call Arun. Call Jan 15 times.", ["Call Arun. Call January 15 times."]),
            ("Please archive the file.", "Please archive the file.", ["Please archived the file.", "Please delete the file."]),
            ("Ask Smith with a Y to join.", "Ask Smith with a Y to join.", ["Ask Smyth to join.", "Ask Smith to join."]),
            // The spelling parser has no correction cue here. Keep the note.
            ("Ask Sara without the H to join.", "Ask Sara without the H to join.", ["Ask Sarah to join.", "Ask Sara to join."]),
            ("Walk the first thousand miles.", "Walk the 1st thousand miles.", ["Walk the first thousand minutes."]),
            ("Walk one thousand crore miles.", "Walk one thousand crore miles.", ["Walk one thousand crore minutes."]),
            ("Upload the report.", "Upload the report.", ["Done.", "Sure, happy to help.", "Upload the report. Done."]),
            ("I ran for an hour and a half.", "I ran for 1.5 hours.", ["I ran for 1 hour.", "I ran for 1.5 minutes."]),
            ("Add a cup and a half of flour.", "Add 1.5 cups of flour.", ["Add 0.5 cups of flour."]),
            ("Set a one hundred second timer.", "Set a 100 second timer.", ["Set a 102nd timer.", "Set a 100 minute timer."]),
            ("Add a cup and a half teaspoon.", "Add a cup and a half teaspoon.", ["Add 1.5 cups."]),
            ("Use half a cup.", "Use 1/2 cup.", ["Use 2/1 cup.", "Use 1/4 cup.", "Use 1/2 gallon."]),
            ("Use 1/2 cup.", "Use 0.5 cup.", ["Use January 2 cup.", "Use 1/2/3 cup."]),
            ("Use three quarters of a gallon.", "Use 3/4 gallon.", ["Use 4/3 gallon."]),
            ("Walk a quarter mile.", "Walk 1/4 mile.", ["Walk 1/4 minute."]),
            ("Meet on 1/2.", "Meet on 1/2.", ["Meet on 0.5.", "Meet on February 1."]),
            ("Add a cup of flour.", "Add 1 cup of flour.", ["Add 2 cups of flour.", "Add 1 ounce of flour."]),
            ("Add an ounce of water.", "Add 1 ounce of water.", ["Add 1 gallon of water."]),
            ("Walk a mile.", "Walk 1 mile.", ["Walk 1 meter."]),
            ("Meet on the first of May.", "Meet on May 1st.", ["Meet on May 2nd.", "Meet on March 1st."]),
            ("Call Priya on the twenty-second of March.", "Call Priya on March 22.", ["Call Priya on March 2.", "Call Jo on March 22."]),
            ("Email Jo on the thirty first of July.", "Email Jo on July 31st.", ["Email Jo on June 30th."]),
            ("Call Priya in five minutes.", "Call Priya in 5 min.", ["Call Priya in 5 hr.", "Call Maya in 5 min."]),
            ("Remind Jo in two hours.", "Remind Jo in 2 hrs.", ["Remind Jo in 2 min."]),
            ("Call Min in five minutes.", "Call Min in 5 min.", ["Call Minute in 5 min."]),
            ("Call Priya on May twenty first.", "Call Priya on May 21st.", ["Call Maya on May 21st.", "Call Priya on May 1st."]),
            ("Email Jo on March twenty second.", "Email Jo on March 22.", ["Email Jo on May 22.", "Email Jo on March 2."]),
            ("Remind Arun on July 31st.", "Remind Arun on July thirty first.", ["Remind Arun on July thirtieth."]),
            ("Send invoice to Priya.", "Send invoice to Priya.", ["Send the invoice to Priya.", "Send the invoice to Maya.", "Send the invoice to Priya and Jo."]),
            ("Call Priya. Report ready.", "Call Priya. Report ready.", ["Call Priya. The report is ready.", "Call Maya. The report is ready.", "Call Priya. The report was ready.", "Call Priya. The report is not ready."]),
            ("Call Priya. Send Bill to Maya.", "Call Priya. Send Bill to Maya.", ["Call Priya. Send the bill to Maya."]),
            ("Call Priya, no wait, call Arun. Skip to 01:30 in the video.", "Call Arun. Skip to 01:30 in the video.", ["Call Arun. Skip to 1:30 AM in the video."]),
            ("Dispense in twenty ten milligram doses.", "Dispense in twenty ten milligram doses.", ["Dispense in 2010 milligram doses."]),
            ("Call Priya. She's ready.", "Call Priya. She is ready.", ["Call Maya. She is ready."]),
            ("Walk 5 meters.", "Walk 5 m.", ["Walk 5 min.", "Walk 5 km."]),
            ("From a quarter to one million dollars.", "From a quarter to one million dollars.", ["From 12:45 million dollars.", "From $0.25 to $1 million."]),
            ("Pay Priya fifty dollars.", "Pay Priya $50.", ["Pay Maya $50."]),
            ("Run a sixty-second ad.", "Run a 60-second ad.", ["Run a 62nd ad."]),
            ("Add a thirty-second intro.", "Add a 30-second intro.", ["Add a 32nd intro."]),
            ("Allocate a quarter to 3 teams.", "Allocate a quarter to 3 teams.", ["Allocate 2:45 teams."]),
            ("There are 5 past 10 million.", "There are 5 past 10 million.", ["There are 10:05 million."]),
            ("Nineteen thirty works.", "19:30 works.", ["1930 works."]),
            ("The first thousand users.", "The 1st thousand users.", ["The 1st million users.", "The 1st users."]),
            ("Pay the first thousand dollars.", "Pay the 1st thousand dollars.", ["Pay the first million dollars."]),
            ("We need one thousand crore.", "We need one thousand crore.", ["We need 1,000."]),
            ("Walk 1.5 million miles.", "Walk 1,500,000 miles.", ["Walk 1.5 million minutes."]),
            ("Set the timer to 10:00.", "Set the timer to 10:00.", ["Set the timer to 10."]),
            ("Meet at 17:00, no wait, 18:00.", "Meet at 18:00.", ["Meet at 18."]),
            ("Meet at 08:00, no wait, 09:00.", "Meet at 09:00.", ["Meet at 9."]),
            ("Meet on Dec 28.", "Meet on December 28.", ["Meet on Nov 28."]),
            ("Meet on Jan 15.", "Meet on January 15.", ["Meet on Feb 15."]),
            ("Increase by 1/20%.", "Increase by 1/20%.", ["Increase by 20/1%.", "Increase by January 20%."]),
            ("Use 1/20 on January 20.", "Use 1/20 on January 20.", ["Use 20/1 on January 20."]),
            ("Meet on 4/5.", "Meet on 4/5.", ["Meet on 5/4.", "Meet on April 5."]),
            ("Meet on Tuesday.", "Meet on Tuesday.", ["Meet on Wednesday."]),
            ("Call Priya Kumar.", "Call Priya Kumar.", ["Call Priya Shah.", "Call Priya."]),
            ("Send it to Priya.", "Send it to Priya.", ["Send it to Maya."]),
            ("Call 1 800 555 1234.", "Call 1 (800) 555-1234.", ["Call 1 (800) 555-1235."]),
            ("Dial five five five one two three four.", "Dial 555-1234.", ["Dial 555-1235."]),
            ("We have twenty ten dollar bills.", "We have 20 ten-dollar bills.", ["We have 2010 dollar bills."]),
            ("Take a half second pause.", "Take a 0.5-second pause.", ["Take a 0.5 2nd pause."]),
            ("Use 2 milligrams - 5 milligrams.", "Use 2mg–5mg.", ["Use 2mg–5g."]),
            ("Use five to ten milligrams.", "Use 5mg–10mg.", ["Use 5mg–10g."]),
            ("Call Priya, scratch that, call at five thirty.", "Call Priya, scratch that, call at 5:30.", ["Call at 5:30."]),
            ("Delete the file, scratch that, archive the file.", "Delete the file, scratch that, archive the file.", ["Archived the file."]),
            ("Call Priya, never mind, call Arun.", "Call Priya, never mind, call Arun.", ["Call Priya, never mind, call Maya."]),
            ("Pay fifty dollars.", "Pay $50.", ["Pay $15.", "Pay €50."]),
            ("Pay ₹1,50,000.", "Pay ₹150,000.", ["Pay ₹1,90,000."]),
            ("The discount is 12.5%.", "The discount is 12.5%.", ["The discount is 99.5%."]),
            ("Spend $1.5 million.", "Spend $1.5 million.", ["Spend $1.5 billion."]),
            ("The budget is two million.", "The budget is 2 million.", ["The budget is 2 billion."]),
            ("We raised 1.5 million.", "We raised 1.5 million.", ["We raised 1.5 billion."]),
            ("No, thanks.", "No. Thanks.", ["Thanks."]),
            ("No, I think we should wait.", "No. I think we should wait.", ["I think we should wait."]),
            ("Send it to Priya. No, scratch that, send it to Arun.", "Send it to Arun.", ["Send it to Priya."]),
            ("Send it to Priya. Actually, never mind, send it to Arun.", "Send it to Arun.", ["Send it to Priya."]),
            ("Meet on Tuesday. Not Tuesday, Wednesday.", "Meet on Wednesday.", ["Meet on Tuesday."]),
            ("Wait, send it to Arun.", "Wait, send it to Arun.", ["Send it to Arun.", "Send it to Maya."]),
            ("Send it today, never mind, send it tomorrow.", "Send it tomorrow.", ["Send it today."]),
            ("Send it to Priya, I mean, Arun should review it.", "Send it to Priya, I mean, Arun should review it.", ["Arun should review it.", "Priya should review it."]),
            ("Meet at 9 no wait 10.", "Meet at 10.", ["Meet at 9."]),
            ("Meet on May first.", "Meet on May 1st.", ["Meet on May 2nd."]),
            ("Take the second exit.", "Take the 2nd exit.", ["Take the exit."]),
            ("The first thousand users.", "The 1st thousand users.", ["The 2nd thousand users."]),
            ("Ship in twenty twenty six.", "Ship in 2026.", ["Ship in 2025."]),
            ("Before twenty thirty.", "Before 2030.", ["Before 2031."]),
            ("After nineteen ninety nine.", "After 1999.", ["After 1990."]),
            ("Valid until twenty twenty eight.", "Valid until 2028.", ["Valid until 2027."]),
            ("Pay two hundred dollars fifty to three hundred dollars.", "Pay $200.50 to $300.", ["Pay $200 to $300."]),
            ("I paid 10, and half was refunded.", "I paid 10. And half was refunded.", ["I paid 10. Half was refunded.", "I paid 10.5 was refunded."]),
            ("Call Priya, scratch that, call, uh, after lunch.", "Call Priya, scratch that, call after lunch.", ["Call after lunch."]),
            ("Call Priya, scratch that, actually call after lunch.", "Call Priya, scratch that, actually call after lunch.", ["Call after lunch."]),
            ("Ask Priya, I mean, please ask her manager.", "Ask Priya, I mean, please ask her manager.", ["Please ask her manager."]),
            ("Delete the file, scratch that, archive it by noon.", "Delete the file, scratch that, archive it by 12 PM.", ["Archive it by noon."]),
            ("Call Priya, scratch that, call after lunch. Pay fifty dollars.", "Call Priya, scratch that, call after lunch. Pay $50.", ["Call after lunch. Pay $50."]),
            ("Call Priya, actually, pay one point five million dollars.", "Call Priya, actually, pay $1,500,000.", ["Call Priya, actually, pay $150."]),
            ("Call Priya, actually, call at 5:30 p.m. Tomorrow we ship.", "Call Priya, actually, call at 5:30 PM. Tomorrow we ship.", ["Call at 5:30 PM. Tomorrow we ship."]),
            ("Pay around five to ten dollars.", "Pay around $5–$10.", ["Pay around $9:55."]),
            ("Wait around five to ten minutes.", "Wait around 5–10 minutes.", ["Wait around 9:55 minutes."]),
            ("Watch the second video.", "Watch the 2nd video.", ["Watch the video."]),
            ("Start the second timer.", "Start the 2nd timer.", ["Start the timer."]),
            ("Take a second break.", "Take a 2nd break.", ["Take a break."]),
            ("I am free at nineteen thirty.", "I am free at 19:30.", ["I am free at 19:31."]),
            ("I am free at 10:00.", "I am free at 10.", ["I am free at 11."]),
            ("Meet at nineteen thirty and finish by midnight.", "Meet at 19:30 and finish by midnight.", ["Meet at 19:30 and finish by noon."]),
            ("Meet at 17:00 and confirm before 5 PM.", "Meet at 5 PM and confirm before 5 PM.", ["Meet at 5 AM and confirm before 5 PM."]),
            ("Walk a km.", "Walk 1 km.", ["Walk 1 m."]),
            ("Meet at 09:00 and leave at nine thirty.", "Meet at 9:00 and leave at 9:30.", ["Meet at 9 and leave at 9:30."]),
            ("Meet at 9:00 and leave at 17:00.", "Meet at 9 and leave at 5 PM.", ["Meet at 9 and leave at 5 AM."]),
            ("Ship v one point five.", "Ship v1.5.", ["Ship v1.6."]),
            ("Use model X two point five.", "Use model X 2.5.", ["Use model Y 2.5."]),
            ("Meet between 09:00 and 17:00.", "Meet between 9 AM and 5 PM.", ["Meet between 9 AM and 5 AM."]),
            ("Call Priya. 00:00 works.", "Call Priya. Midnight works.", ["Call Maya. Midnight works."]),
            ("From one crore to one crore twenty lakh rupees.", "From ₹10,000,000 to ₹12,000,000.", ["From ₹10,000,000 to ₹10,000,000."]),
            ("From two trillion to two trillion five billion dollars.", "From $2,000,000,000,000 to $2,005,000,000,000.", ["From $2,000,000,000,000 to $2,000,000,000,000."]),
            ("Meet at a quarter to midnight.", "Meet at 11:45 PM.", ["Meet at 11:45 AM."]),
            ("Meet on the third.", "Meet on the 3rd.", ["Meet on the 4th."]),
            ("Reduce by 1/20.", "Reduce by 1/20.", ["Reduce by 20/1.", "Reduce by January 20."]),
            ("Reduce by 1/20 kg.", "Reduce by 1/20 kg.", ["Reduce by 20/1 kg."]),
            ("Meet on December the 28th.", "Meet on 12/28.", ["Meet on November the 28th."]),
            ("Meet on the 28th of December.", "Meet on 28/12.", ["Meet on the 28th of November."]),
            ("Meet on 28 December.", "Meet on December 28.", ["Meet on 28 November."]),
            ("Reach 500-1000 in revenue.", "Reach 500 to 1000 in revenue.", ["Reach 5,001,000 in revenue."]),
            ("Text 100 five today.", "Text 100 5 today.", ["Text 1,005 today."]),
            ("Meet on December twenty eighth, twenty twenty six.", "Meet on December 28, 2026.", ["Meet on December 28, 2025."]),
            ("Wait one second.", "Wait 1 sec.", ["Wait 2 sec.", "Wait 1 2nd."]),
            ("Wait one second, then call me.", "Wait 1 sec, then call me.", ["Wait 2 sec, then call me."]),
            ("Meet on May twenty first.", "Meet on May 21st.", ["Meet on May 22nd.", "Meet on May 1st."]),
            ("Meet on May twenty first.", "Meet on May 21.", ["Meet on May 22."]),
            ("Meet on May third.", "Meet on May 3.", ["Meet on May 4."]),
            ("Meet at 09:00 and leave at 17:00.", "Meet at 9:00 and leave at 17:00.", ["Meet at 9 and leave at 17:00."]),
            ("Meet at nine thirty and leave at 5 PM.", "Meet at 9:30 and leave at 17:00.", ["Meet at 9:30 and leave at 05:00."]),
            ("Option B: two dollars and fifty cents.", "Option B: $2.50.", ["Option B: $25."]),
            ("Option B: $2.50.", "Option B: $2.50.", ["Option B: 2. 50 cents."]),
            ("Thanks. 17:00 works.", "Thanks. 5 PM works.", ["Thanks. 5 AM works."]),
            ("From 09:00–17:00.", "From 9 AM–5 PM.", ["From 9 AM–5 AM."]),
            ("Between two lakh fifty thousand and three lakh rupees.", "Between ₹250,000 and ₹300,000.", ["Between ₹250,000 and ₹30,000."]),
            ("Meet at five-thirty PM.", "Meet at 17:30.", ["Meet at 05:30."]),
            ("Meet at a quarter to noon.", "Meet at 11:45 AM.", ["Meet at 11:45 PM."]),
            ("Reach 1000-2000 in revenue.", "Reach 1000 to 2000 in revenue.", ["Reach 10,002,000 in revenue."]),
            ("Meet on December twenty eighth.", "Meet on 12/28.", ["Meet on 11/28.", "Meet on 12/27.", "Meet on November 28."]),
            ("Meet on 28/12.", "Meet on December 28th.", ["Meet on December 27th."]),
            ("We need a dozen eggs.", "We need 12 eggs.", ["We need 1 egg.", "We need 13 eggs."]),
            ("Order two dozen rolls.", "Order 24 rolls.", ["Order 2 rolls.", "Order 12 rolls."]),
            ("Order half a dozen rolls.", "Order 6 rolls.", ["Order 12 rolls."]),
            ("Wait a minute.", "Wait 1 minute.", ["Wait 2 minutes."]),
            ("Take a tablet daily.", "Take 1 tablet daily.", ["Take 2 tablets daily."]),
            ("Book June 12th.", "Book June twelfth.", ["Book June thirteenth."]),
            ("Wait one second.", "Wait 1 second.", ["Wait 2 seconds."]),
            ("Use one and a half.", "Use 1.5.", ["Use 1.", "Use 1.05."]),
            ("Use one and a half cups.", "Use 1.5 cups.", ["Use 1 cup.", "Use 15 cups."]),
            ("Wait two and a half hours.", "Wait 2.5 hours.", ["Wait 2 hours."]),
            ("Walk half a mile.", "Walk 0.5 miles.", ["Walk 5 miles."]),
            ("Dial nine one one.", "Dial 911.", ["Dial 991.", "Dial 91."]),
            ("Dial nine one one.", "Dial 9-1-1.", ["Dial 9-1-2."]),
            ("Call 555 1234.", "Call 555-1234.", ["Call 555-1235."]),
            ("Call 555 1234.", "Call 555–1234.", ["Call 555–1432."]),
            ("Call 555 123 4567.", "Call (555) 123-4567.", ["Call (555) 123-4568."]),
            ("Dial 1 800 555 1234.", "Dial +1-800-555-1234.", ["Dial 1 (800) 555-1235."]),
            ("Call me at five five five one two three four.", "Call me at 555-1234.", ["Call me at 555-1235."]),
            ("My number is 555 123 4567.", "My number is (555) 123-4567.", ["My number is 555-123-4657."]),
            ("We need vitamin B twelve.", "We need vitamin B12.", ["We need vitamin B2.", "We need vitamin D12."]),
            ("Ship in Q three.", "Ship in Q3.", ["Ship in Q4.", "Ship in 3."]),
            ("Ship in Q3.", "Ship in Q three.", ["Ship in Q4.", "Ship in Q."]),
            ("Use five milligrams.", "Use 5mg.", ["Use 50mg.", "Use 5g.", "Use 5."]),
            ("Use 2.5ml.", "Use 2.5 milliliters.", ["Use 2.5L.", "Use 25 ml."]),
            ("Use a liter.", "Use 1 L.", ["Use 1 ml."]),
            ("Increase by five to ten percent.", "Increase by 5–10%.", ["Increase by 9:55%."]),
            ("Use around two to five milligrams.", "Use around 2mg–5mg.", ["Use around 4:58 mg.", "Use around 2g–5mg."]),
            ("Use five to ten milligrams.", "Use 5 mg to 10 mg.", ["Use 5 mg to 11 mg."]),
            ("Delete the second recording.", "Delete the 2nd recording.", ["Delete the recording.", "Delete the 3rd recording."]),
            ("Call Priya, scratch that, uh, call after lunch.", "Call Priya, scratch that, call after lunch.", ["Call after lunch."]),
            ("Call Priya, actually, pay fifty dollars.", "Call Priya, actually, pay $50.00.", ["Call Priya, actually, pay $50.05."]),
            ("Call Priya, actually, pay one and a half dollars.", "Call Priya, actually, pay $1.50.", ["Call Priya, actually, pay $1.05."]),
            ("Call Priya, actually, pay 1.5 million dollars.", "Call Priya, actually, pay $1,500,000.", ["Call Priya, actually, pay $1,500."]),
            ("Call Priya, actually, call at 5 p.m. Send it.", "Call Priya, actually, call at 5 PM. Send it.", ["Call Priya, actually, call at 5 AM. Send it."]),
            ("Text one five-dollar coupon.", "Text 1 five-dollar coupon.", ["Text a $15 coupon."]),
            ("Count twenty ten dollar bills.", "Count 20 ten-dollar bills.", ["Count 2010 dollar bills."]),
            ("Ship by twenty twenty six.", "Ship by 2026.", ["Ship by 2025."]),
            ("From twenty twenty four to twenty twenty six.", "From 2024 to 2026.", ["From 2026 to 2024."]),
            ("Nineteen thirty works.", "19:30 works.", ["19:35 works."]),
            ("Set a twenty second timer.", "Set a 20-second timer.", ["Set a 22nd timer.", "Set a 2nd timer."]),
            ("Meet on May twenty second.", "Meet on May 22nd.", ["Meet on May 2nd."]),
            ("Delete the file, actually, archive it at nine.", "Delete the file, actually, archive it at 9.",
             ["Delete the file, actually, archived it at 9.", "Delete the file, actually, archive it at 7.", "Archive it at 9."]),
            ("Call Priya, actually, call ASAP please.", "Call Priya, actually, call ASAP, please.", ["Call ASAP, please."]),
            ("Call Priya, actually, call at five thirty.", "Call Priya, actually, call at 5:30.", ["Call at 5:30."]),
            ("Call Priya, actually, pay fifty dollars.", "Call Priya, actually, pay $50.", ["Pay $50."]),
            ("Call Priya, scratch that, uh, call after lunch.", "Call Priya, scratch that, uh, call after lunch.", ["Call after lunch."]),
            ("Notify Priya, I mean, tell her manager.", "Notify Priya, I mean, tell her manager.", ["Tell her manager."]),
            ("Review the file, scratch that, please archive it today.", "Review the file, scratch that, please archive it today.", ["Please archive it today."]),
            ("Use 5 to 10 cups.", "Use 5-10 cups.", ["Use 510 cups."]),
            ("Meet at nineteen thirty.", "Meet at 19:30.", ["Meet at 19:13."]),
            ("Meet at twenty fifteen.", "Meet at 20:15.", ["Meet at 20:50."]),
            ("Meet at 17:00.", "Meet at 5 PM.", ["Meet at 5 AM.", "Meet at 5."]),
            ("Meet at 5:15 PM.", "Meet at 17:15.", ["Meet at 05:15.", "Meet at 17:50."]),
            ("Meet at midnight.", "Meet at 00:00.", ["Meet at noon."]),
            ("Meet at five PM.", "Meet at 17:00.", ["Meet at 05:00."]),
            ("Meet at five thirty PM.", "Meet at 17:30.", ["Meet at 05:30."]),
            ("Meet at half past five PM.", "Meet at 17:30.", ["Meet at 05:30."]),
            ("Meet at 05:00 AM.", "Meet at 5 AM.", ["Meet at 5 PM."]),
            ("Meet at 17:00.", "Meet at 05:00 PM.", ["Meet at 05:00 AM."]),
            ("Meet at 09:00.", "Meet at 9:00.", ["Meet at 9."]),
            ("Use 2 milligrams - 5 milligrams.", "Use 2–5 mg.", ["Use 2–6 mg."]),
            ("Use a kg.", "Use 1 kg.", ["Use 1 g."]),
            ("Use an ml.", "Use 1 ml.", ["Use 1 L."]),
            ("Dial nine one one in an emergency.", "Dial 911 in an emergency.", ["Dial 991 in an emergency."]),
            ("Order part B012.", "Order part B012.", ["Order part B12.", "Order part B 12."]),
            ("Call Priya, no wait, call Arun. Increase by five to ten.", "Call Arun. Increase by 5 to 10.", ["Call Arun. Increase by 9:55."]),
            ("Call Priya, no wait, call Arun at a quarter to twelve PM.", "Call Arun at 11:45 AM.", ["Call Arun at 11:45 PM."]),
            ("Call Priya, no wait, call Arun at a quarter to twelve AM.", "Call Arun at 11:45 PM.", ["Call Arun at 11:45 AM."]),
            ("Call Priya, no wait, call Arun at a quarter to one PM.", "Call Arun at 12:45 PM.", ["Call Arun at 12:45 AM."]),
            ("Call Priya, no wait, call Arun. Set the timer to 00:30.", "Call Arun. Set the timer to 00:30.", ["Call Arun. Set the timer to 12:30 AM."]),
            ("Meet at 5 PM today and 5 PM tomorrow.", "Meet at 17:00 today and 5 PM tomorrow.", ["Meet at 05:00 today and 5 PM tomorrow."]),
            ("Meet at 09:30 and again at 09:30.", "Meet at 9:30 and again at 9:30 AM.", ["Meet at 9:30 and again at 9:30 PM."]),
            ("We counted two lakh fifty thousand votes.", "We counted 250,000 votes.", ["We counted 200,000 votes."]),
            ("We need two trillion five billion.", "We need 2,005,000,000,000.", ["We need 2,050,000,000,000."]),
            ("Pay one crore twenty lakh rupees.", "Pay ₹12,000,000.", ["Pay ₹10,000,000."]),
            ("I am free at 09:30.", "I am free at 9:30.", ["I am free at 9:03."]),
            ("Tell the PM to meet at nineteen thirty.", "Tell the PM to meet at 19:30.", ["Tell the PM to meet at 19:13."]),
            ("Meet at 09:30 and leave at 5 PM.", "Meet at 9:30 and leave at 5 PM.", ["Meet at 9:30 and leave at 5 AM."]),
            ("Meet at 00:00.", "Meet at midnight.", ["Meet at 0.", "Meet at zero."]),
            ("Meet at 05:00.", "Meet at 5 AM.", ["Meet at 5.", "Meet at 5 PM."]),
            ("Meet at 17:00.", "Meet at 17:00.", ["Meet at 17."]),
            ("Set a 1.5-second timer.", "Set a 1.5 seconds timer.", ["Set a 1.5 2nd timer."]),
            ("Use a half second pause.", "Use a 0.5-second pause.", ["Use a 0.5 2nd pause."]),
            ("Spell it with an L.", "Spell it with an L.", ["Spell it with 1 liter."]),
            ("Play a G.", "Play a G.", ["Play 1 gram."]),
            ("Meet at half past five.", "Meet at 5:30.", ["Meet at 5.", "Meet at 5:13."]),
            ("Meet at ten past five.", "Meet at 5:10.", ["Meet at 10:05."]),
            ("Meet at a quarter to one.", "Meet at 12:45.", ["Meet at 1:15."]),
            ("Count twenty ten-dollar bills.", "Count 20 ten-dollar bills.", ["Count 2010 dollar bills."]),
            ("Meet at nine, no wait, ten.", "Meet at 9:00, no wait, 10:00.", ["Meet at 9:00, no wait, 11:00."]),
            ("Pay two hundred dollars fifty.", "Pay $200.50.", ["Pay $200."]),
            ("I paid 10, and half was refunded.", "I paid 10, and half was refunded.", ["I paid 10.5 was refunded."]),
            ("Call Priya, scratch that, call after lunch.", "Call Priya, scratch that, call after lunch.", ["Call after lunch."]),
            ("Email Priya, I mean, email her manager.", "Email Priya, I mean, email her manager.", ["Email her manager."]),
            ("Call Priya, actually, call ASAP please.", "Call Priya, actually, call ASAP please.", ["Call ASAP please."]),
            ("Delete the file, scratch that, archive it today.", "Delete the file, scratch that, archive it today.", ["Archive it today."]),
            ("Meet at 09:30.", "Meet at 9:30.", ["Meet at 9:03."]),
            ("In twenty twenty six.", "In 2026.", ["In 2025."]),
            ("We need 2 trillion.", "We need 2,000,000,000,000.", ["We need 2.", "We need two billion."]),
            ("Use 2.5 hundred.", "Use 250.", ["Use 2.5."]),
            ("Count a lakh.", "Count 100,000.", ["Count a crore."]),
            ("Call Priya, never mind, call Arun.", "Call Priya. Never mind. Call Arun.", ["Call Priya. Never mind. Call Jo."]),
            ("Meet at 9, no wait, 10.", "Meet at 9, no wait, 10.", ["Meet at 9, no wait, 11."]),
            ("Delete the file, scratch that, archive it.", "Delete the file, scratch that, archive it.", ["Archive it."]),
            ("Call Priya, I mean, call O'Neil.", "Call O’Neil.", ["Call Neil."]),
            ("Delete the file, actually, archive the file.", "Delete the file, actually, archive the file.",
             ["Archive the file, actually, archive the file."]),
            ("We need two million.", "We need 2,000,000.", ["We need 2 billion.", "We need two.", "We need millions."]),
            ("We need 2 billion.", "We need two billion.", ["We need 2 million.", "We need 3 billion."]),
            ("Count one point five million votes.", "Count 1,500,000 votes.", ["Count 1.5 billion votes.", "Count 150,000 votes."]),
            ("The change is minus two thousand.", "The change is -2,000.", ["The change is 2,000."]),
            ("Pay two million dollars.", "Pay $2,000,000.", ["Pay $2 billion.", "Pay two million."]),
            ("Use fifteen percent.", "Use 15%.", ["Use 50%.", "Use 15."]),
            ("Do not call Priya.", "Don't call Priya.", ["Call Priya.", "Called Priya."]),
            ("Do not deploy until tests pass.", "Don't deploy until tests pass.", ["Deploy until tests pass.", "Do not deploy until tests fail."]),
            ("Call Arun if tests pass.", "Call Arun if tests pass.", ["Call Arun.", "Call Arun if tests fail."]),
            ("Meet at 10, no wait, 9.", "Meet at 9.", ["Meet at 10.", "Meet at 9 PM.", "Met at 9."]),
            ("Meet at nine no wait ten.", "Meet at 10.", ["Meet at 9.", "Meet at 11."]),
            ("Room 101, I mean, 2.", "Room 101, I mean, 2.", ["Room 2."]),
        ]
        for cue in ["no wait", "I mean", "scratch that", "never mind", "actually"] {
            cases += [
                ("Call Priya, \(cue), call O'Neil.", "Call O’Neil.", ["Call Neil."]),
                ("Send it to Priya, \(cue), ask Arun.", "Ask Arun.", ["Ask Priya.", "Do not ask Arun."]),
                ("Meet at nine, \(cue), ten.", "Meet at 9, \(cue), 10.", ["Meet at 9, \(cue), 11."]),
            ]
            for target in ["ASAP", "Collect", "Both", "First"] {
                let phrase = "Call Priya, \(cue), call \(target)."
                cases.append((phrase, phrase, ["Call \(target)."]))
            }
            cases += [
                ("Meet at 9, \(cue), 10.", "Meet at 10.", ["Meet at 9.", "Meet at 11.", "Meet at 10 tomorrow."]),
                ("Call Priya, \(cue), call Arun.", "Call Arun.", ["Call Priya.", "Called Arun.", "Call Maya.", "Call Arun. Pay Jo."]),
                ("Send it to Priya, \(cue), email Arun.", "Email Arun.", ["Send it to Priya.", "Email Priya.", "Emailed Arun.", "Email Arun and Maya."]),
                ("Delete the file \(cue) archive the file.", "Archive the file.", ["Delete the file.", "Archived the file.", "Archive the folder."]),
                ("Do not call Priya, \(cue), call Arun.", "Do not call Priya, \(cue), call Arun.", ["Call Arun."]),
                ("If tests pass, delete the file, \(cue), archive the file.", "If tests pass, delete the file, \(cue), archive the file.", ["Archive the file."]),
            ]
        }
        for (unit, other) in [("", "%"), ("%", " kg"), (" kg", " g"), (" mg", " ml"), (" minutes", " hours"), (" cups", " miles")] {
            for n in [1, 3] {
                let fraction = "Reduce by \(n)/20\(unit)."
                cases.append((fraction, fraction, ["Reduce by 20/\(n)\(unit).", "Reduce by \(n)/21\(unit).",
                    "Reduce by \(n == 1 ? "January" : "March") 20\(unit).", "Reduce by \(n)/20\(other).", "Reduce by \(n) 20\(unit)."]))
                let value = "Use \(n).5\(unit)."
                cases.append((value, value, ["Use \(n).6\(unit).", "Use \(n).5\(other).", "Use -\(n).5\(unit)."]))
                let range = "Use \(n)-20\(unit)."
                cases.append((range, "Use \(n) to 20\(unit).", ["Use 20-\(n)\(unit).", "Use \(n)20\(unit).", "Use \(n)-20\(other)."]))
            }
        }
        for month in ["December", "May", "March"] {
            for date in ["\(month) the 28th", "the 28th of \(month)", "28th \(month)", "28 \(month)", "\(month) 28", "28th of \(month) 2026", "2026 \(month) 28", "twenty eighth of \(month)"] {
                let raw = "Meet on \(date)."
                cases.append((raw, raw, [raw.replacingOccurrences(of: month, with: "November"), raw.replacingOccurrences(of: "28", with: "27").replacingOccurrences(of: "eighth", with: "seventh")]))
            }
        }
        for date in ["2026-12-28", "28/12/2026", "12/28/2026", "2026/12/28"] {
            let raw = "Meet on \(date)."
            cases.append((raw, raw, ["12", "28", "2026"].map { raw.replacingOccurrences(of: $0, with: "11") }))
        }
        for hour in [1, 5, 11] {
            cases.append(("Meet at \(hour):25 PM.", "Meet at \(hour + 12):25.", ["Meet at \(hour):25 AM.", "Meet at \(hour + 12):26."]))
        }
        for verb in ["Call", "Text", "Contact", "Reach"] {
            for groups in ["500-1000", "500–1000", "1000-2000"] {
                let raw = "\(verb) \(groups) in revenue."
                cases.append((raw, raw, ["\(verb) \(groups.filter(\.isNumber)) in revenue."]))
            }
            cases.append(("\(verb) 100 five today.", "\(verb) 100 5 today.", ["\(verb) 1,005 today."]))
            cases.append(("\(verb) Priya tomorrow.", "\(verb) Priya tomorrow.", ["\(verb) Maya tomorrow.", "Do not \(verb.lowercased()) Priya tomorrow."]))
        }
        for prefix in ["Call", "Dial", "Text", "My number is"] {
            cases.append(("\(prefix) 555 123 4567.", "\(prefix) 555-123-4567.", ["\(prefix) 555-123-4568.", "\(prefix) 555-123-456."]))
            for formatted in ["(555) 123-4567", "555-123-4567"] {
                let compact = "\(prefix) 5551234567."
                let grouped = "\(prefix) \(formatted)."
                cases.append((compact, grouped, ["\(prefix) 555-123-4568."]))
                cases.append((grouped, compact, ["\(prefix) 5551234568."]))
            }
        }
        for unit in ["minutes", "hours", "milligrams", "kg", "days", "miles", "cups"] {
            for lead in ["In twenty", "Twenty"] {
                let phrase = "\(lead) fifteen \(unit)."
                let joined = lead == "Twenty" ? "2015" : "In 2015"
                cases.append((phrase, phrase, ["\(joined) \(unit)."]))
            }
        }
        for (word, n, noun) in [("twenty", 20, "demo"), ("sixty", 60, "ad"), ("thirty", 30, "intro")] {
            cases.append(("Record a \(word)-second \(noun).", "Record a \(n)-second \(noun).",
                          ["Record a \(n + 2)nd \(noun).", "Record a \(n)-minute \(noun)."]))
        }
        for raw in ["Send the invoice to Priya.", "Forward it to Priya.", "Share the file with Priya.", "Pay Priya fifty dollars.", "Remind Priya tomorrow.", "Reply to Priya.", "Ping Priya.", "CC Priya."] {
            cases.append((raw, raw, [raw.replacingOccurrences(of: "Priya", with: "Maya")]))
        }
        for raw in ["Send Priya the invoice.", "Forward Priya the report.", "Give Priya the file.", "Assign Priya the ticket.",
                    "Write Priya a note.", "Copy Priya on the email.", "Deliver Priya the package.", "Transfer Priya the money."] {
            cases.append((raw, raw, [raw.replacingOccurrences(of: "Priya", with: "Maya"), raw.replacingOccurrences(of: "Priya ", with: "")]))
        }
        for (action, past, object) in [
            ("Submit", "Submitted", "form"), ("Fix", "Fixed", "bug"), ("Upload", "Uploaded", "report"),
            ("Add", "Added", "file"), ("Write", "Wrote", "email"), ("Give", "Gave", "report"),
            ("Assign", "Assigned", "ticket"), ("Deliver", "Delivered", "letter"), ("Transfer", "Transferred", "file"),
            ("Push", "Pushed", "branch"), ("Revert", "Reverted", "change"), ("Restart", "Restarted", "server"),
            ("Print", "Printed", "document"), ("Sign", "Signed", "contract"), ("Build", "Built", "app"), ("Test", "Tested", "app"),
            ("Archive", "Archived", "file"), ("Forward", "Forwarded", "report"), ("Merge", "Merged", "PR"),
            ("Cancel", "Canceled", "order"), ("Save", "Saved", "file"), ("Open", "Opened", "file"),
            ("Close", "Closed", "file"), ("Share", "Shared", "file"), ("Review", "Reviewed", "report"),
            ("Book", "Booked", "trip"), ("Schedule", "Scheduled", "meeting"), ("Update", "Updated", "app"),
            ("Create", "Created", "file"), ("Remove", "Removed", "file")
        ] {
            let raw = "\(action) the \(object)."
            cases.append((raw, raw, ["\(past) the \(object).", "I \(past.lowercased()) the \(object)."]))
        }
        for (phrase, changed) in [("Gram is ready.", "G is ready."), ("G is ready.", "Gram is ready."),
                                  ("I spoke with Gram.", "I spoke with G.")] {
            cases.append(("Call Priya, no wait, call Arun. \(phrase)", "Call Arun. \(phrase)", ["Call Arun. \(changed)"]))
        }
        for (raw, valid, invalid) in cases {
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            input.language = "en"
            for candidate in [valid] + invalid {
                let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                    { _, _, _ in (candidate, .sameLine) }
                }
                XCTAssertEqual(result.notice == nil, candidate == valid, "\(raw) → \(candidate)")
                if candidate == valid { XCTAssertEqual(result.cleanedTranscript, valid, raw) }
                else { XCTAssertNotEqual(result.cleanedTranscript, candidate, raw) }
            }
        }
    }

    func testContinuousSpeechRejectsChangedMeaningWithoutField() async throws {
        for (raw, unsafe, expected) in [
            ("Pay fifty dollars.", "Pay $15.", "Pay fifty dollars."),
            ("Pay fifty dollars.", "Pay €50.", "Pay fifty dollars."),
            ("Pay fifty dollars.", "Pay 50.", "Pay fifty dollars."),
            ("Pay $ 50.", "Pay £ 50.", "Pay $ 50."),
            ("The fare is fifty euro cents.", "The fare is €50.", "The fare is fifty euro cents."),
            ("The fare is fifty euro cents.", "The fare is $0.50.", "The fare is fifty euro cents."),
            ("Pay a eurocent.", "Pay 50.", "Pay a eurocent."),
            ("Pay one point five dollars.", "Pay $1.05.", "Pay one point five dollars."),
            ("Pay a dollar and fifty cents.", "Pay $0.50.", "Pay a dollar and fifty cents."),
            ("Pay one and a half dollars.", "Pay $0.50.", "Pay one and a half dollars."),
            ("The cost is half a million dollars.", "The cost is $1 million.", "The cost is half a million dollars."),
            ("Pay fifty pounds.", "Pay 50 lb.", "Pay fifty pounds."),
            ("Pay a pound fifty.", "Pay £1.", "Pay a pound fifty."),
            ("Pay two dollars fifty.", "Pay $2.", "Pay two dollars fifty."),
            ("Pay a pound. Twenty lakh rupees.", "Pay £1.20. ₹2,000,000.", "Pay a pound. Twenty lakh rupees."),
            ("Do not pay the weight training fee of fifty pounds.", "Do not pay the weight training fee of 50 lb.", "Do not pay the weight training fee of fifty pounds."),
            ("It does not weigh more than an item worth fifty pounds.", "It does not weigh more than an item worth 50 lb.", "It does not weigh more than an item worth fifty pounds."),
            ("The package weighs fifty pounds.", "The package weighs £50.", "The package weighs fifty pounds."),
            ("The package weighs fifty pounds.", "The package weighs 15 lbs.", "The package weighs fifty pounds."),
            ("The package weighs in at fifty pounds.", "The package weighs in at £50.", "The package weighs in at fifty pounds."),
            ("Pay fifty U.S. dollars.", "Pay fifteen U.S. dollars.", "Pay fifty U.S. dollars."),
            ("The weight isn’t fifty pounds.", "The weight isn’t £50.", "The weight isn’t fifty pounds."),
            ("The weight of the box is fifty pounds.", "The weight of the box is £50.", "The weight of the box is fifty pounds."),
            ("It weighs three-quarters of a pound.", "It weighs £0.75.", "It weighs three-quarters of a pound."),
            ("It weighs fifteen pounds, not fifty pounds.", "It weighs 15 lb, not £50.", "It weighs fifteen pounds, not fifty pounds."),
            ("The increase is five percent.", "The increase is 50%.", "The increase is five percent."),
            ("The interest is five per cent.", "The interest is fifty per cent.", "The interest is five per cent."),
            ("Pay 50 USD.", "Pay 50 GBP.", "Pay 50 USD."),
            ("The price is between fifty and one hundred dollars.", "The price is between fifteen and one hundred dollars.", "The price is between fifty and one hundred dollars."),
            ("It costs from fifty to one hundred dollars.", "It costs from 15 to 100 dollars.", "It costs from fifty to one hundred dollars."),
            ("From fifty to seventy five cents.", "From $50 to $0.75.", "From fifty to seventy five cents."),
            ("Increase by 1.5–2.5%.", "Increase by 9.5–2.5%.", "Increase by 1.5–2.5%."),
            ("Pay fifty to one hundred dollars.", "Pay fifteen to one hundred dollars.", "Pay fifty to one hundred dollars."),
            ("Pay 50 to 100 USD.", "Pay 15 to 100 USD.", "Pay 50 to 100 USD."),
            ("Pay fifty to seventy five cents.", "Pay fifteen to seventy five cents.", "Pay fifty to seventy five cents."),
            ("From five hundred to a thousand dollars.", "From 50 to $1,000.", "From five hundred to a thousand dollars."),
            ("Between five hundred and one thousand and fifty dollars.", "Between $500 and $1,000 and $50.", "Between five hundred and one thousand and fifty dollars."),
            ("Budget\nfifty to one hundred dollars.", "Budget\nfifteen to one hundred dollars.", "Budget.\nFifty to one hundred dollars."),
            ("Pay (50 to 100 dollars).", "Pay (15 to 100 dollars).", "Pay (50 to 100 dollars)."),
            ("Call Priya, no wait, call right after lunch.", "Call right after lunch.", "Call Priya, no wait, call right after lunch."),
            ("Call Priya, no wait, call during lunch.", "Call during lunch.", "Call Priya, no wait, call during lunch."),
            ("Call Priya, no wait, call with video.", "Call with video.", "Call Priya, no wait, call with video."),
            ("Call Priya, no wait, call collect.", "Call collect.", "Call Priya, no wait, call collect."),
            ("Call Priya, no wait, call Arun with Jo. Email Maya.", "Call Arun. With Jo email Maya.", "Call Arun with Jo. Email Maya."),
            ("Call Priya, no wait, call Arun. Please send Bill.", "Call Arun. Please send the bill.", "Call Arun. Please send Bill."),
            ("Call Priya, no wait, call Arun. Please send O'Neil.", "Call Arun. Please send the O'Neil.", "Call Arun. Please send O'Neil."),
            ("Call Priya, no wait, call Arun. Please send James’ report.", "Call Arun. Please send the James’ report.", "Call Arun. Please send James’ report."),
            ("Call Priya, no wait, call Arun. Please send d’Angelo.", "Call Arun. Please send the d’Angelo.", "Call Arun. Please send d’Angelo."),
            ("Call Priya, no wait, call Arun. Weight: fifty pounds.", "Call Arun. Weight: £50.", "Call Arun. Weight: fifty pounds."),
            ("Call Priya, no wait, call Arun. Send it. Emails are late.", "Call Arun. Send it. Email is late.", "Call Arun. Send it. Emails are late."),
            ("Call Priya, no wait, call Arun. Email Maya in five minutes. Send the invoice.", "Call Arun. Email Maya. In five minutes send the invoice.", "Call Arun. Email Maya in five minutes. Send the invoice."),
            ("Do not pay two dollars fifty to one hundred dollars.", "Do not pay $2 and $50 to $100.", "Do not pay two dollars fifty to one hundred dollars."),
            ("Ask Priya, no wait, ask whether the invoice is ready.", "Ask whether the invoice is ready.", "Ask Priya, no wait, ask whether the invoice is ready."),
            ("Call Priya, no wait, call Arun. Email Maya at noon. Send the invoice.", "Call Arun. Email Maya. At noon send the invoice.", "Call Arun. Email Maya at noon. Send the invoice."),
            ("Call Priya, no wait, call Arun. Email Maya. At five thirty send the invoice.", "Call Arun. Email Maya at 5:30. Send the invoice.", "Call Arun. Email Maya. At five thirty send the invoice."),
            ("Call Priya, no wait, call Arun. Email Maya at night. Send it.", "Call Arun. Email Maya. At night send it.", "Call Arun. Email Maya at night. Send it."),
            ("Call Priya, no wait, call Arun. Email Maya at around noon. Send it.", "Call Arun. Email Maya. At around noon send it.", "Call Arun. Email Maya at around noon. Send it."),
            ("Call Priya, no wait, call Arun. Email Maya around Monday. Send it.", "Call Arun. Email Maya. Around Monday send it.", "Call Arun. Email Maya around Monday. Send it."),
            ("Call Priya, no wait, call Arun. Email Maya at half past five. Send it.", "Call Arun. Email Maya. At half past five send it.", "Call Arun. Email Maya at half past five. Send it."),
            ("Call Priya, no wait, call Arun. Email Maya at a quarter past five. Send it.", "Call Arun. Email Maya. At a quarter past five send it.", "Call Arun. Email Maya at a quarter past five. Send it."),
            ("From one to two hundred dollars.", "From $1 to $200.", "From one to two hundred dollars."),
            ("From one hundred to two hundred thousand dollars.", "From $100 to $200,000.", "From one hundred to two hundred thousand dollars."),
            ("Budget—fifty to one hundred dollars.", "Budget—fifteen to one hundred dollars.", "Budget—fifty to one hundred dollars."),
            ("Pay “fifty to one hundred dollars”.", "Pay “fifteen to one hundred dollars”.", "Pay “fifty to one hundred dollars”."),
            ("From one to two lakh rupees.", "From fifty to two lakh rupees.", "From one to two lakh rupees."),
            ("From one hundred and fifty to two hundred dollars.", "From one hundred and fifteen to two hundred dollars.", "From one hundred and fifty to two hundred dollars."),
            ("Between one hundred and fifty and two hundred dollars.", "Between one hundred and fifteen and two hundred dollars.", "Between one hundred and fifty and two hundred dollars."),
            ("From one to two thousand dollars.", "From $1 to $2,000.", "From one to two thousand dollars."),
            ("Between one hundred and two hundred dollars.", "Between three hundred and two hundred dollars.", "Between one hundred and two hundred dollars."),
            ("Do not pay fifty dollars.", "Do not pay -50 USD.", "Do not pay fifty dollars."),
            ("Pay fifty dollars.", "Pay −$50.", "Pay fifty dollars."),
            ("Pay fifty dollars.", "Pay $-50.", "Pay fifty dollars."),
            ("Call Priya, no wait, call after lunch.", "Call after lunch.", "Call Priya, no wait, call after lunch."),
            ("Email Maya no wait email tomorrow.", "Email tomorrow.", "Email Maya no wait email tomorrow."),
            ("Call Priya, no wait, call at noon.", "Call at noon.", "Call Priya, no wait, call at noon."),
            ("Call Priya, no wait, call Arun. Email Maya at 5 PM. Tomorrow we ship.", "Call Arun. Email Maya at 5 PM tomorrow. We ship.", "Call Arun. Email Maya at 5 PM. Tomorrow we ship."),
            ("Call Priya, no wait, call Arun. Email Maya at 5 PM. On Monday we ship.", "Call Arun. Email Maya at 5 PM on Monday. We ship.", "Call Arun. Email Maya at 5 PM. On Monday we ship."),
            ("Call Priya, no wait, call Arun. Email Maya at 5 PM. Next week we ship.", "Call Arun. Email Maya at 5 PM next week. We ship.", "Call Arun. Email Maya at 5 PM. Next week we ship."),
            ("The weight will be fifty pounds.", "The weight will be £50.", "The weight will be fifty pounds."),
            ("The increase is 5-10%.", "The increase is 7–10%.", "The increase is 5-10%."),
            ("Pay EUR 50.", "Pay EUR 15.", "Pay EUR 50."),
            ("Quote in euros 50 per seat.", "Quote in euros: $0.50 per seat.", "Quote in euros 50 per seat."),
            ("Quote 2 million euros 50 per seat.", "Quote €2,000,000.50 per seat.", "Quote 2 million euros 50 per seat."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun at noon. Send Jo the invoice.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun at noon. Delete the file.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun at noon. Forward this to Jo.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun at midnight.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun at 5 PM. Tomorrow we ship.", "Call Arun at 5 PM tomorrow. We ship.", "Call Arun at 5 PM. Tomorrow we ship."),
            ("Call Priya, no wait, call Arun at noon please.", "Call Arun please.", "Call Arun at noon please."),
            ("Call Priya, no wait, call Arun by five thirty.", "Call Arun by 5:45.", "Call Arun by five thirty."),
            ("Call Priya, no wait, call Arun at five PM.", "Call Arun at 5 AM.", "Call Arun at five PM."),
            ("Call Priya, no wait, call Arun tomorrow at noon.", "Call Arun today at noon.", "Call Arun tomorrow at noon."),
            ("Call Priya, no wait, call Arun St. Clair.", "Call Arun St. John.", "Call Arun St. Clair."),
            ("No changes.", "No. Changes.", "No changes."),
            ("No, changes.", "No. Changes.", "No, changes."),
            ("The weight is fifty pounds, fifty pounds is the fee.", "The weight is 50 lb, 50 lb is the fee.", "The weight is fifty pounds, fifty pounds is the fee."),
            ("Email Priya, no wait, email Arun at noon.", "Email Arun at noon. Archive the report.", "Email Arun at noon."),
            ("Call Priya, no wait, call Arun at noon. Email Maya.", "Call Arun at noon. Email Jo.", "Call Arun at noon. Email Maya."),
            ("Call Priya, no wait, call Arun. Please send report.", "Call Arun. Please send the invoice.", "Call Arun. Please send report."),
            ("Call Priya, no wait, call Arun. Asked Jo to send the invoice.", "Call Arun. Ask Jo to send the invoice.", "Call Arun. Asked Jo to send the invoice."),
            ("Call Priya, no wait, call Arun. Ask Jo to send the invoice.", "Call Arun. Asked Jo to send the invoice.", "Call Arun. Ask Jo to send the invoice."),
            ("Call Priya, no wait, call Arun. Email Jo.", "Call Arun. Emailed Jo.", "Call Arun. Email Jo."),
            ("Call Priya, no wait, call Arun. Jo's sent the invoice.", "Call Arun. Jo is sent the invoice.", "Call Arun. Jo's sent the invoice."),
            ("Call Priya, no wait, call Arun. He’s not sent the invoice.", "Call Arun. He is not sent the invoice.", "Call Arun. He’s not sent the invoice."),
            ("Call Priya, no wait, call Arun. Text Jo: pay fifty dollars.", "Call Arun. Text Jo. Pay $50.", "Call Arun. Text Jo: pay fifty dollars."),
            ("Call Priya, no wait, call Arun. Text Jo. Pay fifty dollars.", "Call Arun. Text Jo: pay $50.", "Call Arun. Text Jo. Pay fifty dollars."),
            ("Call Priya, no wait, call Arun. The invoice due tomorrow.", "Call Arun. The invoice is due today.", "Call Arun. The invoice due tomorrow."),
            ("Call Priya, no wait, call Arun.", "Call Priya.", "Call Arun."),
            ("Email Priya, no wait, email her manager.", "Email her manager.", "Email Priya, no wait, email her manager."),
            ("Email Priya, no wait, email this team.", "Email this team.", "Email Priya, no wait, email this team."),
            ("Call Arun, no wait, call his assistant.", "Call his assistant.", "Call Arun, no wait, call his assistant."),
            ("Call Priya, no wait, call Arun.", "Call Jo.", "Call Arun."),
            ("Call Priya, no wait, call Arun.", "Call Jo. Call Arun.", "Call Arun."),
            ("Call Priya, no wait, call Arun.", "Call Arun, Jo, and Maya.", "Call Arun."),
            ("Call Priya, no wait, call Arun.", "Call Arun, or Jo.", "Call Arun."),
            ("Call Priya, no wait, call Arun.", "Call Arun as well as Jo.", "Call Arun."),
            ("Call Priya, no wait, call Arun.", "Call Arun with Jo.", "Call Arun."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun with Jo at noon.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun at noon. Email Jo.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun at noon.", "Call Arun as well as Jo at noon.", "Call Arun at noon."),
            ("Call Priya, no wait, call Arun K. Kumar.", "Call Arun K. Sharma.", "Call Arun K. Kumar."),
            ("Call Priya, no wait, call Dr. Arun Kumar.", "Call Dr. Arun Sharma.", "Call Dr. Arun Kumar."),
            ("Call Priya, no wait, call Mr. Arun.", "Call Mr. Jo.", "Call Mr. Arun."),
            ("Call Priya, no wait, call uh Arun.", "Call Jo.", "Call Arun."),
            ("Call Priya, no wait, call uh… Arun.", "Call Jo.", "Call Arun."),
            ("Call Priya, no wait, call uh. Arun.", "Call Jo.", "Call Arun."),
            ("Call Priya, no wait, call uh... Arun.", "Call Jo.", "Call Arun."),
            ("Call Priya, no wait, call, uh, Arun.", "Call Jo.", "Call Arun."),
            ("Call Priya, no wait, call um, Arun Kumar.", "Call Arun Sharma.", "Call Arun Kumar."),
            ("Call Priya, no wait, call Arun Kumar.", "Call Arun Sharma.", "Call Arun Kumar."),
            ("Call Priya, no wait, call Arun Kumar.", "Call Arun.", "Call Arun Kumar."),
            ("Call Priya, no wait, call Arun Kumar.", "Call Arun Kumar and Priya.", "Call Arun Kumar."),
            ("Call Priya, no wait, call Arun.", "Call Arun and Priya.", "Call Arun."),
            ("Call Priya, no wait, call Jean-Luc.", "Call Jean-Paul.", "Call Jean-Luc."),
            ("Call Priya, no wait, call Jean-Luc.", "Call Jean.", "Call Jean-Luc."),
            ("Call Priya, no wait, call Arun, no wait, call Maya.", "Call Arun.", "Call Maya."),
            ("Call Priya, no wait, call Arun.", "Call Arun. Email Priya.", "Call Arun."),
            ("Call O’Neil, no wait, call Arun.", "Call Arun. Email O'Neil.", "Call Arun."),
            ("Call Priya, no wait, call Arun.", "Call Arun. Email Priya’s assistant.", "Call Arun."),
            ("Call Priya, no wait, call Arun Kumar by five thirty.", "Call Arun Sharma by 5:30.", "Call Arun Kumar by five thirty."),
            ("Do not ship. Call Priya, no wait, call Arun.", "Ship. Call Arun.", "Do not ship. Call Arun."),
            ("Call Priya, no wait, call Arun if it fails.", "Call Arun if it passes.", "Call Arun if it fails."),
            ("Call Priya, no wait, call Arun. Do not pay fifty dollars.", "Call Arun. Pay $50.", "Call Arun. Do not pay fifty dollars."),
            ("Do not publish until I approve.", "Publish until I approve.", "Do not publish until I approve."),
            ("Do not publish until I approve.", "Do not. Publish until I approve.", "Do not publish until I approve."),
            ("Send it if I agree.", "Send it. If I agree.", "Send it if I agree."),
            ("Wait. If it fails, call me.", "Wait if it fails. Call me.", "Wait. If it fails, call me."),
            ("Wait. If it fails call me.", "Wait if it fails. Call me.", "Wait. If it fails call me."),
            ("Do not ship it. Until Sarah confirms.", "Do not. Ship it until Sarah confirms.", "Do not ship it. Until Sarah confirms."),
            ("Send it if I agree, please.", "Send it. If I agree, please.", "Send it if I agree, please."),
            ("Ship it with no changes.", "Ship it with changes.", "Ship it with no changes."),
            ("Do not pay until I can check it.", "Do not pay. Until I can check it.", "Do not pay until I can check it."),
            ("Send it if I agree please.", "Send it. If I agree please.", "Send it if I agree please."),
            ("Do not merge it.", "Do not.", "Do not merge it."),
            ("Do not pay ₹1,50,000.", "Do not pay ₹1,90,000.", "Do not pay ₹1,50,000."),
            ("Do not exceed point five percent.", "Do not exceed 5%.", "Do not exceed point five percent."),
            ("Um. Delete the file.", "I deleted the file.", "Delete the file."),
            ("I can't send it.", "I will not send it.", "I can't send it."),
            ("Do not pay $1.50.", "Do not pay $1.90.", "Do not pay $1.50."),
            ("Do not exceed 12.5%.", "Do not exceed 99.5%.", "Do not exceed 12.5%."),
            ("Um, delete the file.", "I deleted the file.", "Delete the file."),
            ("Ask Jo to call Ann.", "Ask Ann to call Jo.", "Ask Jo to call Ann."),
            ("Can Jo call Ann?", "Can Ann call Jo?", "Can Jo call Ann?"),
            ("Can I go? Will you stay?", "Will I go? Can you stay?", "Can I go? Will you stay?"),
            ("Ann won't call yet. Jo will call.", "Ann will call. Jo won't call.", "Ann won't call yet. Jo will call."),
            ("Ann has never paid yet. Jo has paid.", "Ann has paid. Jo has never paid.", "Ann has never paid yet. Jo has paid."),
            ("Ann never pays.", "Ann is never paid.", "Ann never pays."),
            ("Ann is never paid.", "Ann never pays.", "Ann is never paid."),
            ("He’s never paid.", "He never pays.", "He’s never paid."),
            ("I’d never pay.", "I never pay.", "I’d never pay."),
            ("I’d not pay.", "I am not paid.", "I’d not pay."),
            ("Ann needn't call yet. Jo need call.", "Ann need call. Jo needn't call.", "Ann needn't call yet. Jo need call."),
            ("Ann need not call yet. Jo need call.", "Ann need call. Jo need not call.", "Ann need not call yet. Jo need call."),
            ("Ann shall not call yet. Jo shall call.", "Ann shall call. Jo shall not call.", "Ann shall not call yet. Jo shall call."),
            ("Ann shan't call yet. Jo shall call.", "Ann shall call. Jo shan't call.", "Ann shan't call yet. Jo shall call."),
            ("Do not pay until there is no check.", "Do not pay. Until there is no check.", "Do not pay until there is no check."),
            ("Meet today, no wait, tomorrow.", "Meet today.", "Meet tomorrow."),
            ("The budget is 15,000, I mean, 50,000 dollars.", "The budget is $15,000.", "The budget is 50,000 dollars."),
            ("Do not pay until I get the check.", "Do not pay. Until I get the check.", "Do not pay until I get the check."),
            ("Can we meet Tuesday, no wait, Wednesday?", "Can we meet Tuesday?", "Can we meet Wednesday?"),
            ("Call me unless it fails.", "Call me if it fails.", "Call me unless it fails."),
            ("Call me if the tests pass.", "Call me if the tests fail.", "Call me if the tests pass."),
            ("Do not call Ann. Call Jo.", "Call Ann. Do not call Jo.", "Do not call Ann. Call Jo."),
            ("Send it now.", "Do not send it now.", "Send it now."),
            ("Do not pay fifty dollars.", "Do not pay $15.", "Do not pay fifty dollars."),
            ("Do not pay ten dollars and five cents.", "Do not pay $10.50.", "Do not pay ten dollars and five cents."),
            ("Do not pay $50.", "Do not pay €50.", "Do not pay $50."),
            ("Do not pay six hundred Indian rupees.", "Do not pay ₹60.", "Do not pay six hundred Indian rupees."),
            ("Do not spend one point five million dollars.", "Do not spend $2.5 million.", "Do not spend one point five million dollars."),
            ("Do not spend $1.5 million.", "Do not spend $1.5 billion.", "Do not spend $1.5 million."),
            ("What is the date?", "The date is Monday.", "What is the date?"),
            ("Can you send it", "Can you send it.", "Can you send it?"),
            ("Can I go? Please reply.", "Can I go. Please reply.", "Can I go? Please reply."),
            ("Do not approve it.", "Do not reject it.", "Do not approve it."),
            ("Delete the file.", "I deleted the file.", "Delete the file."),
            ("Send it Tuesday no make that Wednesday do not attach it.", "Send it Tuesday. Do not attach it.",
             "Send it Wednesday. Do not attach it.")
        ] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (unsafe, .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice, raw)
            XCTAssertEqual(result.cleanedTranscript, expected, raw)
        }
    }

    func testContinuousSpeechRespectsQuestionAfterCursor() async throws {
        let raw = "Can you send"
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        for (after, written, accepted) in [(" the invoice?", raw, true), (" the invoice. Are you there?", raw, false),
                                           (" the invoice?", raw + ".", false), (" the invoice?", raw + "!", false)] {
            let field = FocusedFieldCapture()
            field.set(nil, surroundingText: SurroundingText(before: "", after: after))
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (written, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, after.contains(".") ? "Can you send?" : raw)
            XCTAssertEqual(result.notice, accepted ? nil : CloudTranscriptionService.changedNotice)
        }
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "", after: " the invoice?"))
        let explicit = TranscriptionResult(rawTranscript: "Can you send? ", cleanedTranscript: "Can you send? ", modelID: "live")
        let fallback = try await service.write(explicit, context: DictationContext(focusedField: field), onHeard: nil) { _ in nil }
        XCTAssertEqual(fallback.cleanedTranscript, "Can you send?")
    }

    func testContinuousSpeechChecksOnlyTheRestartSuffix() async throws {
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "2. Reserve the hotel.", after: ""))
        for amount in ["$3, plus tax.", "-3, approximately."] {
            let input = TranscriptionResult(rawTranscript: amount, cleanedTranscript: amount, modelID: "live")
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (amount, .sameLine) }
            }
            XCTAssertEqual(result.cleanedTranscript, amount)
        }
        let item = TranscriptionResult(rawTranscript: "3, rent a car.", cleanedTranscript: "3, rent a car.", modelID: "live")
        let wrong = try await service.write(item, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("4. Rent a car.", .sameLine) }
        }
        XCTAssertNotNil(wrong.notice)
        XCTAssertNotEqual(wrong.cleanedTranscript, "4. Rent a car.")
        for answer in ["3. Rent a car.", "Rent a car."] {
            let result = try await service.write(item, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (answer, .sameLine) }
            }
            XCTAssertNil(result.notice)
            XCTAssertEqual(result.cleanedTranscript, "3. Rent a car.")
        }
        field.set(nil, surroundingText: SurroundingText(before: "Thanks. Can you send me", after: ""))
        let raw = "Can you send me the invoice?"
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        for response in [raw, "the invoice?"] {
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (response, .sameLine) }
            }
            XCTAssertNil(result.notice)
            XCTAssertEqual(result.cleanedTranscript, "the invoice?")
        }
        field.set(nil, surroundingText: SurroundingText(before: "Please pay", after: ""))
        let payment = TranscriptionResult(rawTranscript: "Please pay fifty dollars.", cleanedTranscript: "Please pay fifty dollars.", modelID: "live")
        let rejected = try await service.write(payment, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("Please pay €50.", .sameLine) }
        }
        XCTAssertEqual(rejected.notice, CloudTranscriptionService.changedNotice)
        XCTAssertEqual(rejected.cleanedTranscript, "fifty dollars.")
        SettingsStore().setTidyStyle(.lists)
        let notes = "Please pay fifty dollars. Keep the receipt."
        let items = TranscriptionResult(rawTranscript: notes, cleanedTranscript: notes, modelID: "live")
        let list = try await service.write(items, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("Please pay €50. Keep the receipt.", .sameLine) }
        }
        XCTAssertEqual(list.notice, CloudTranscriptionService.changedNotice)
        XCTAssertEqual(list.cleanedTranscript, "- Fifty dollars\n- Keep the receipt")
        field.set(nil, surroundingText: SurroundingText(before: "Call", after: ""))
        let call = "Call Priya, no wait, call Arun. Pay fifty dollars."
        let correction = TranscriptionResult(rawTranscript: call, cleanedTranscript: call, modelID: "live")
        let contacts = try await service.write(correction, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, _ in ("Call Arun. Pay €50.", .sameLine) }
        }
        XCTAssertEqual(contacts.notice, CloudTranscriptionService.changedNotice)
        XCTAssertEqual(contacts.cleanedTranscript, "- Arun\n- Pay fifty dollars")
        SettingsStore().setTidyStyle(.sentences)
        for response in ["Call Arun. Pay $50.", "Arun. Pay $50."] {
            let result = try await service.write(correction, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (response, .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
            XCTAssertEqual(result.cleanedTranscript, "Arun. Pay fifty dollars.")
        }
        field.set(nil, surroundingText: SurroundingText(before: "Please", after: ""))
        let request = "Please, call Priya, no wait, call Arun. Pay fifty dollars."
        let polite = TranscriptionResult(rawTranscript: request, cleanedTranscript: request, modelID: "live")
        for response in ["Please call Arun. Pay $50.", "call Arun. Pay $50."] {
            let result = try await service.write(polite, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in (response, .sameLine) }
            }
            XCTAssertNil(result.notice)
            XCTAssertEqual(result.cleanedTranscript, "call Arun. Pay $50.")
        }
    }

    func testContinuousSpeechDeclinesGrammarRewritesEvenBesideCorrections() async throws {
        let rows = [
            ("Text Priya, no wait, text Arun. He text every day.", "Text Arun. He texts every day."),
            ("Call Priya, no wait, call Arun. The calls is late.", "Call Arun. The calls are late."),
            ("Call Priya, no wait, call Arun. The invoice due tomorrow.", "Call Arun. The invoice is due tomorrow."),
            ("Call Priya, no wait, call Arun. Please send report.", "Call Arun. Please send the report."),
            ("Call Priya, no wait, call Arun. He call every day.", "Call Arun. He calls every day."),
            ("Call Priya, no wait, call Arun. He ask Jo every day.", "Call Arun. He asks Jo every day."),
            ("Do not call. The files is ready at five thirty.", "Do not call. The files are ready at 5:30."),
            ("Do not sent the invoice.", "Do not send the invoice."),
            ("Why you are late?", "Why are you late?"),
            ("Can you tell me where is the invoice?", "Can you tell me where the invoice is?"),
            ("The files is not ready.", "The files are not ready."),
            ("The file not ready.", "The file is not ready."),
            ("He do not send invoices.", "He does not send invoices."),
            ("Do not shipped until the tests passes.", "Do not ship until the tests pass."),
            ("Don't email Stacy until I approve.", "Don't email Stacey until I approve.")
        ]
        for (raw, edit) in rows {
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "standard")
            input.language = "en"
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (edit, .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice, raw)
            XCTAssertNotEqual(result.cleanedTranscript, edit, raw)
        }
    }

    func testTermOnlyNamesRespectTheWritersUnchangedWords() async throws {
        DictionaryStore().add(term: "Stacey")
        DictionaryStore().add(term: "Jon")
        let field = FocusedFieldCapture()
        for before in ["", "Start here.", "Email Stacy first."] {
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            for (raw, edit) in [
                ("Pay Stacy fifty dollars.", "Pay Stacy $50."),
                ("Don't email Stacy until I approve.", "Don’t email Stacy until I approve."),
                ("Don't email Stacy until I approve.", "Don't email Stacey until I approve."),
                ("Don't email Stacy until I approve.", "  Don't email Stacey until I approve.  "),
                ("Pay Stacy and John fifty dollars.", "Pay Stacey and John $50."),
                ("Call Stacy first. Email Stacy later.", "Call Stacy first. Email Stacey later."),
                ("Call Stacy first. Email Stacy later.", "Call Stacey first. Email Stacy later."),
                ("Call Stacy today and call Stacy tomorrow.", "Call Stacy today and call Stacey tomorrow."),
                ("Call Stacy today and call Stacy tomorrow.", "Call Stacey today and call Stacy tomorrow."),
                ("Call Priya, no wait, call Stacy at five thirty.", "Call Stacy at 5:30.")
            ] {
                var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
                input.language = "en"
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                    { _, _, deadline in
                        if edit.contains("email Stacey") { XCTAssertEqual(deadline, 15, before) }
                        return (edit, .sameLine)
                    }
                }
                XCTAssertNil(result.notice, "\(before): \(edit)")
                XCTAssertEqual(result.cleanedTranscript, edit.trimmingCharacters(in: .whitespaces), before)
            }
            let raw = "Pay Stacy fifty dollars."
            var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
            input.language = "en"
            for edit in ["Pay Stacy $60.", "Pay Staci $50.", "Pay Stacey $60."] {
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                    { _, _, _ in (edit, .sameLine) }
                }
                XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice, edit)
                XCTAssertNotEqual(result.cleanedTranscript, edit)
                if edit.contains("Stacy") { XCTAssertEqual(result.cleanedTranscript, raw, before) }
            }
        }
    }

    func testContinuousSpeechUsesDictionarySpellingsAcrossCorrections() async throws {
        let field = FocusedFieldCapture()
        for before in ["", "Start here."] {
            field.set(nil, surroundingText: SurroundingText(before: before, after: ""))
            for (raw, edit, explicit) in [
                ("Pay Stacy fifty dollars.", "Pay Stacey $50.", false),
                ("Don't email Stacy until I approve.", "Don't email Stacey until I approve.", false),
                ("Call Priya, no wait, call Arun. Email Stacy.", "Call Arun. Email Stacey.", true),
                ("Call Priya, scratch that, call Stacy after lunch.", "Call Priya, scratch that, call Stacey after lunch.", true),
                ("Call Priya, no wait, call Laxmi.", "Call Lakshmi.", true),
                ("Call Priya, no wait, call Aroon.", "Call Arun.", true)
            ] {
                DictionaryStore().save([])
                DictionaryStore().add(term: "Stacey", misspelling: explicit ? "Stacy" : nil)
                if explicit {
                    DictionaryStore().add(term: "Arun", misspelling: "Aroon")
                    DictionaryStore().add(term: "Lakshmi", misspelling: "Laxmi")
                }
                var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
                input.language = "en"
                let wrong = edit.replacingOccurrences(of: "Call Arun", with: "Call Maya")
                    .replacingOccurrences(of: "Stacey", with: "Mary").replacingOccurrences(of: "Lakshmi", with: "Maya")
                for candidate in [edit, wrong] {
                    let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                        { _, _, _ in (candidate, .sameLine) }
                    }
                    XCTAssertEqual(result.notice == nil, candidate == edit, "\(before): \(raw) → \(candidate)")
                    if candidate == edit { XCTAssertEqual(result.cleanedTranscript, edit, raw) }
                    else { XCTAssertNotEqual(result.cleanedTranscript, candidate, raw) }
                }
            }
        }
    }

    func testContinuousSpeechAllowsEquivalentAmountsAndSpellings() async throws {
        for (raw, written) in [("Do not pay fifty dollars.", "Do not pay $50."),
                               ("Pay fifty dollars.", "Pay $50."),
                               ("Pay 50 USD.", "Pay $50."),
                               ("Pay $ 50.", "Pay $50."),
                               ("Pay £ 50.", "Pay £50."),
                               ("The fare is fifty euro cents.", "The fare is €0.50."),
                               ("Pay one euro cent.", "Pay €0.01."),
                               ("Pay a eurocent.", "Pay €0.01."),
                               ("Pay two euros and five euro cents.", "Pay €2.05."),
                               ("Do not pay two dollars fifty to one hundred dollars.", "Do not pay $2.50 to $100."),
                               ("The price is between fifty and one hundred dollars.", "The price is between $50 and $100."),
                               ("It costs from fifty to one hundred dollars.", "It costs from $50 to $100."),
                               ("From fifty to seventy five cents.", "From $0.50 to $0.75."),
                               ("From one hundred and fifty to two hundred dollars.", "From $150 to $200."),
                               ("Between one hundred and fifty and two hundred dollars.", "Between $150 and $200."),
                               ("From one to one thousand dollars.", "From $1 to $1,000."),
                               ("From five hundred to a thousand dollars.", "From $500 to $1,000."),
                               ("From one thousand to two thousand five hundred dollars.", "From $1,000 to $2,500."),
                               ("From one hundred thousand to two hundred thousand dollars.", "From $100,000 to $200,000."),
                               ("Between five hundred and one thousand and fifty dollars.", "Between $500 and $1,050."),
                               ("Call Priya, no wait, call Arun. Pay a quarter of a million dollars.", "Call Arun. Pay $250,000."),
                               ("Call Priya, no wait, call Arun. It weighs a quarter of a pound.", "Call Arun. It weighs 0.25 lb."),
                               ("Call Priya, no wait, call Arun. Pay two and a quarter dollars.", "Call Arun. Pay $2.25."),
                               ("Call Priya, no wait, call Arun. It weighs a quarter pound.", "Call Arun. It weighs 0.25 lb."),
                               ("Call Priya, no wait, call Arun. We may go.", "Call Arun. We may go."),
                               ("Between one hundred and two hundred dollars.", "Between $100 and $200."),
                               ("Between five hundred and one thousand dollars.", "Between $500 and $1,000."),
                               ("The increase is 5% - 10%.", "The increase is 5%–10%."),
                               ("Call Priya, no wait, call Arun. Add 5-10%.", "Call Arun. Add 5%–10%."),
                               ("The fee is 50 GBP.", "The fee is £50."),
                               ("Pay EUR 50.", "Pay €50."),
                               ("Pay 50 INR.", "Pay ₹50."),
                               ("Pay 50 JPY.", "Pay ¥50."),
                               ("Pay one point five dollars.", "Pay $1.50."),
                               ("Pay a dollar and fifty cents.", "Pay $1.50."),
                               ("Pay a pound and fifty pence.", "Pay £1.50."),
                               ("Pay a pound fifty.", "Pay £1.50."),
                               ("Pay two dollars fifty.", "Pay $2.50."),
                               ("Pay two euros fifty.", "Pay €2.50."),
                               ("Pay two rupees fifty.", "Pay ₹2.50."),
                               ("Pay two dollars. Fifty tickets remain.", "Pay $2. 50 tickets remain."),
                               ("Pay a pound. Twenty lakh rupees.", "Pay £1. ₹2,000,000."),
                               ("Call Priya, no wait, call Arun Jr. Do not wait.", "Call Arun Jr. Don't wait."),
                               ("Call Priya, no wait, call Jr. Do not wait.", "Call Jr. Don't wait."),
                               ("Call Priya, no wait, call Prof. Do not wait.", "Call Prof. Don't wait."),
                               ("Call Priya, no wait, call Main St. Do not wait.", "Call Main St. Don't wait."),
                               ("Quote 2 million euros 50 per seat.", "Quote €2 million: 50 per seat."),
                               ("Quote in euros 50 per seat.", "Quote in euros: 50 per seat."),
                               ("Quote in euros 50.25 per seat.", "Quote in euros: 50.25 per seat."),
                               ("Pay one and a half dollars.", "Pay $1.50."),
                               ("Pay one point five million dollars.", "Pay $1,500,000."),
                               ("Pay one and a half million dollars.", "Pay $1,500,000."),
                               ("The cost is half a million dollars.", "The cost is $0.5 million."),
                               ("Pay two and a quarter dollars.", "Pay $2.25."),
                               ("Pay one dollar.", "Pay $1.00."),
                               ("Pay fifty dollars.", "Pay $50.00."),
                               ("The package weighs fifty pounds.", "The package weighs 50 lb."),
                               ("The package weighs roughly fifty pounds.", "The package weighs roughly 50 lb."),
                               ("The weight will be fifty pounds.", "The weight will be 50 lb."),
                               ("The package weighs a little over fifty pounds.", "The package weighs a little over 50 lb."),
                               ("The package weighs in at fifty pounds.", "The package weighs in at 50 lb."),
                               ("Pay fifty U.S. dollars.", "Pay $50."),
                               ("Pay fifty U.K. pounds.", "Pay £50."),
                               ("The weight is fifty pounds, fifty pounds is the fee.", "The weight is 50 lb, £50 is the fee."),
                               ("The package weighs fifty pounds.", "The package weighs 50 lbs."),
                               ("The weight isn’t fifty pounds.", "The weight isn’t 50 lb."),
                               ("The weight of the box is fifty pounds.", "The weight of the box is 50 lb."),
                               ("It weighs three-quarters of a pound.", "It weighs 0.75 lb."),
                               ("The budget is 1,000,000, I mean, 1,500,000 dollars.", "The budget is $1.5 million."),
                               ("The budget is 1,00,000, I mean, 2,00,000 rupees.", "The budget is ₹2 lakh."),
                               ("Call Priya, no wait, call Arun K. Do not wait.", "Call Arun K. Don't wait."),
                               ("Call Priya, no wait, call Arun, pay fifty dollars.", "Call Arun. Pay $50."),
                               ("Call Priya, no wait, call Arun K. He is late.", "Call Arun K. He’s late."),
                               ("Call Priya, no wait, call Arun, send the report.", "Call Arun. Send the report."),
                               ("It weighs fifteen pounds, not fifty pounds.", "It weighs 15 lb, not 50 lb."),
                               ("It weighs fifteen pounds and costs fifty pounds.", "It weighs 15 lb and costs £50."),
                               ("No, thanks.", "No. Thanks."),
                               ("No, thanks. Send it tomorrow.", "No. Thanks. Send it tomorrow."),
                               ("The increase is 5-10%.", "The increase is 5–10%."),
                               ("Pay $10-$50.", "Pay $10–$50."),
                               ("Call Priya, no wait, call Arun. Use UTF 8.", "Call Arun. Use UTF-8."),
                               ("Call Priya, no wait, call Arun. Pay one dollar.", "Call Arun. Pay $1.00."),
                               ("Call Priya, no wait, call Arun. Pay a dollar fifty.", "Call Arun. Pay $1.50."),
                               ("Call Priya, no wait, call Arun. Pay negative fifty dollars.", "Call Arun. Pay -$50."),
                               ("Call Priya, no wait, call Arun. Pay fifty dollars.", "Call Arun. Pay $50.00."),
                               ("Call Priya, no wait, call Arun. Pay one point five million dollars.", "Call Arun. Pay $1,500,000."),
                               ("Call Priya, no wait, call Arun. Email Maya at noon. Tomorrow we ship.", "Call Arun. Email Maya at 12 PM. Tomorrow we ship."),
                               ("Call Priya, no wait, call Arun. Pay fifty dollars.", "Call Arun. Pay $50."),
                               ("Email Priya, no wait, email Arun. The email is late.", "Email Arun. The email’s late."),
                               ("Call Priya, no wait, call Arun Kumar by five thirty.", "Call Arun Kumar by 5:30."),
                               ("Call Priya, no wait, call Arun at noon.", "Call Arun at 12 PM."),
                               ("Call Priya, no wait, call Arun at noon.", "Call Arun at 12:00pm."),
                               ("Call Priya, no wait, call Arun at noon. Tomorrow we ship.", "Call Arun at 12 PM. Tomorrow we ship."),
                               ("Call Priya, no wait, call Arun at 5:30 p.m. tomorrow.", "Call Arun at 5:30 PM tomorrow."),
                               ("Call Priya, no wait, call Arun at 5:30 p.m., tomorrow.", "Call Arun at 5:30 PM, tomorrow."),
                               ("Call Priya, no wait, call Arun at 5:30 p. m. tomorrow.", "Call Arun at 5:30 PM tomorrow."),
                               ("Call Priya, no wait, call Prof. Cannot wait.", "Call Prof. Can't wait."),
                               ("Call Priya, no wait, call Prof. Will not wait.", "Call Prof. Won't wait."),
                               ("Call Priya, no wait, call Arun at five thirty p m.", "Call Arun at 5:30 PM."),
                               ("Call Priya, no wait, call Arun about the fifty dollars.", "Call Arun about the $50."),
                               ("Call Priya, no wait, call Arun. Priya is late.", "Call Arun. Priya’s late."),
                               ("Call Priya, no wait, call Arun. Jo's sent the invoice.", "Call Arun. Jo’s sent the invoice."),
                               ("Call Priya, no wait, call Arun. Weight: fifty pounds.", "Call Arun. Weight: 50 lb."),
                               ("Call Priya, no wait, call Arun please.", "Call Arun, please."),
                               ("Call Priya, no wait, call Arun because it is not ready.", "Call Arun because it isn’t ready."),
                               ("Call Priya, no wait, call Arun in five minutes.", "Call Arun in 5 minutes."),
                               ("Call Priya, no wait, call Arun. Five thirty call is late.", "Call Arun. 5:30 call is late."),
                               ("Call Priya, no wait, call Arun. Pay around a thousand dollars.", "Call Arun. Pay around $1,000."),
                               ("Call Priya, no wait, call Arun. Email Maya by five-thirty.", "Call Arun. Email Maya by 5:30."),
                               ("Call Priya, no wait, call Arun. Text Jo: pay fifty dollars.", "Call Arun. Text Jo: pay $50."),
                               ("Call Priya, no wait, call Arun. Increase by twenty-five percent.", "Call Arun. Increase by 25%."),
                               ("Notify Priya, no wait, notify Arun that it is not ready.", "Notify Arun that it isn’t ready."),
                               ("Ask Priya, no wait, ask Arun whether it is not ready.", "Ask Arun whether it isn’t ready."),
                               ("Email Priya, no wait, email Arun the fifty dollars invoice.", "Email Arun the $50 invoice."),
                               ("Call Priya, no wait, call Arun thanks.", "Call Arun, thanks."),
                               ("Call Priya, no wait, call Arun but not today.", "Call Arun, but not today."),
                               ("Call Priya, no wait, call Arun five minutes later.", "Call Arun 5 minutes later."),
                               ("Call Priya, no wait, call Arun. If it fails call me.", "Call Arun. If it fails, call me."),
                               ("Call Priya, no wait, call Arun. At five thirty call Maya.", "Call Arun. At 5:30, call Maya."),
                               ("Call Priya, no wait, call Arun. The morning call is late.", "Call Arun. The morning call’s late."),
                               ("Ask Priya, no wait, ask Arun. Please ask whether it is not ready.", "Ask Arun. Please ask whether it isn’t ready."),
                               ("Add Priya, no wait, add Arun. We need to add fifty dollars.", "Add Arun. We need to add $50."),
                               ("Call Priya, no wait, call Arun twenty-five minutes later.", "Call Arun 25 minutes later."),
                               ("Can you send five hundred dollars?", "Can you send $500?"),
                               ("Do not pay two million dollars.", "Do not pay $2 million."),
                               ("Do not pay six hundred Indian rupees.", "Do not pay ₹600."),
                               ("Do not spend one point five million dollars.", "Do not spend $1.5 million."),
                               ("Do not pay nine pounds fifty.", "Do not pay £9.50."),
                               ("Do not pay three thousand Japanese yen.", "Do not pay ¥3,000."),
                               ("Do not pay four crore rupees.", "Do not pay ₹4 crore."),
                               ("Do not exceed twelve percent.", "Do not exceed 12%."),
                               ("The interest is five per cent.", "The interest is 5%."),
                               ("Do not pay ten dollars and fifty cents.", "Do not pay $10.50."),
                               ("Can you send fifty cents?", "Can you send $0.50?"),
                               ("Do not pay one euro and five cents.", "Do not pay €1.05."),
                               ("Do not pay three thousand yen.", "Do not pay ¥3,000."),
                               ("Can you get one thousand copies?", "Can you get 1,000 copies?"),
                               ("Do not ship it. Until I say so.", "Do not ship it until I say so."),
                               ("Check it if it fails call me.", "Check it. If it fails, call me."),
                               ("Um, wait. If it fails, call me.", "Wait. If it fails, call me."),
                               ("Send the file. Call Jo.", "1. Send the file.\n2. Call Jo."),
                               ("Wait. If it fails, call me.", "- Wait.\n- If it fails, call me."),
                               ("Wait. If it fails, call me.", "- Wait\n- If it fails, call me"),
                               ("I can't send it.", "I cannot send it."),
                               ("Keep 'red' here.", "Keep ‘red’\u{00a0}here."),
                               ("We won’t ship until the tests pass.", "We will not ship until the tests pass."),
                               ("Do not delete it.", "Don't delete it."),
                               ("Can you send fifty dollars question mark new paragraph Thanks", "Can you send $50?\n\nThanks."),
                               ("Can we meet Tuesday, no wait, Wednesday?", "Can we meet Wednesday?"),
                               ("If if the tests pass, send me the logs.", "If the tests pass, send me the logs."),
                               ("I'm not ready.", "I am not ready."),
                               ("We’re not shipping.", "We aren’t shipping."),
                               ("It’s not ready.", "It isn’t ready."),
                               ("It isn’t ready.", "It’s not ready."),
                               ("Do not pay. Until I get the check.", "Do not pay until I get the check."),
                               ("The budget is 15,000, I mean, 50,000 dollars.", "The budget is $50,000."),
                               ("The budget is 15,000, I mean, 50,000 dollars.", "The budget is $50,000.00."),
                               ("Do not pay. Until I can check it.", "Do not pay until I can check it."),
                               ("Do not exceed point five percent.", "Do not exceed 0.5%."),
                               ("Do not pay ₹1,50,000.", "Do not pay ₹150,000."),
                               ("During the grace period new line items are frozen.", "During the grace period new line items are frozen."),
                               ("During the grace period new line items are frozen.", "During the grace period, new line items are frozen."),
                               ("Take a half second pause.", "Take a 0.5 second pause.")] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "standard")
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (written, .sameLine) }
            }
            XCTAssertNil(result.notice, raw)
            XCTAssertEqual(result.cleanedTranscript, written)
        }
    }

    func testContinuousSpeechKeepsLiteralsAndLeadingConditions() async throws {
        let quoted = "He said, Open quote, call Priya, no wait, call Arun, close quote."
        let input = TranscriptionResult(rawTranscript: quoted, cleanedTranscript: quoted, modelID: "live")
        let fallback = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in nil }
        XCTAssertTrue(fallback.cleanedTranscript.lowercased().contains("call priya, no wait, call arun"), fallback.cleanedTranscript)
        for raw in ["If the tests pass send it.", "Do not ship. Until it passes, use the old build.",
                    "As if. That would be odd.", "Do not ship until the tests pass let alone today.",
                    "Don't call. Unless it fails send the email.",
                    "Do not ship.\n\nUntil it passes.", "She said “Do not ship. Until it passes.”"] {
            let result = try CloudTranscriptionService.smartResult(
                .init(text: raw, words: [], model: "smart", audioSeconds: 4), context: DictationContext(), replacements: [])
            XCTAssertEqual(result.cleanedTranscript, raw)
        }
    }

    func testContinuousSpeechAcceptsExplicitCorrectionsAndQuestions() async throws {
        for (raw, expected) in [
            ("Call Priya, no wait, call Arun.", "Call Arun."),
            ("Call Priya no wait call Arun.", "Call Arun."),
            ("Email Priya, no wait, email her manager.", "Email Priya, no wait, email her manager."),
            ("Email Priya, no wait, email this team.", "Email Priya, no wait, email this team."),
            ("Notify Jo, no wait, notify their team.", "Notify Jo, no wait, notify their team."),
            ("Call Priya, no wait, call Arun Kumar.", "Call Arun Kumar."),
            ("Call Priya, no wait, call Arun, no wait, call Maya.", "Call Maya."),
            ("Call Priya, no wait, call Arun. Email Priya.", "Call Arun. Email Priya."),
            ("Call Priya. No, wait. Call Arun.", "Call Arun."),
            ("Do not ship. Call Priya, no wait, call Arun if it fails.", "Do not ship. Call Arun if it fails."),
            ("If it fails, call Priya, no wait, call Arun.", "If it fails, call Arun."),
            ("Call Priya, no wait, call Arun. Do not ship.", "Call Arun. Do not ship."),
            ("Check whether. The invoice is ready. Tell me if. It is late.",
             "Check whether the invoice is ready. Tell me if it is late."),
            ("Call Friday no make that Monday do not email.", "Call Monday. Do not email."),
            ("Call Friday, no, make that Monday. Do not email.", "Call Monday. Do not email."),
            ("Call Friday no make that Monday morning, don't email.", "Call Monday morning. Don't email."),
            ("Do not send it. Actually, no, send it.", "Send it."),
            ("Do not send it. Scratch that. Send it.", "Send it."),
            ("The question was if. It could work.", "The question was if it could work."),
            ("Send the file actually no do not send the file.", "Do not send the file."),
            ("Do not send it. Actually, no, call me.", "Do not send it. Actually, no, call me."),
            ("Can you check if the job is ready", "Can you check if the job is ready?")
        ] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "standard")
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in (expected, .sameLine) }
            }
            XCTAssertNil(result.notice, raw)
            XCTAssertEqual(result.cleanedTranscript, expected)
            let fallback = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in nil }
            XCTAssertEqual(fallback.cleanedTranscript, expected)
        }
    }

    func testWriterUsesInjectedKeyAvailability() async throws {
        for provider in CloudProvider.allCases {
            SettingsStore().setCloudProvider(provider)
            let checked = expectation(description: provider.displayName)
            let clients = CloudClients(
                assemblyAI: AssemblyAIClient(apiKey: { if provider == .assemblyAI { checked.fulfill() }; return nil }),
                gemini: GeminiClient(apiKey: { if provider == .gemini { checked.fulfill() }; return nil }))
            let input = TranscriptionResult(rawTranscript: "Send it.", cleanedTranscript: "Send it.", modelID: "live")
            let result = try await CloudTranscriptionService(clients: clients).write(input, context: DictationContext())
            XCTAssertEqual(result.notice, "Used transcript: no approved \(provider.displayName) key for writing")
            XCTAssertEqual(result.cleanedTranscript, "Send it.")
            await fulfillment(of: [checked], timeout: 0.5)
        }
    }

    func testBothWritersDistinguishFailedRetryFromRejectedRewrite() async throws {
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Priya and Lakshmy.", after: ""))
        let raw = "Please ask Priya, I mean Laxmi to call Maya today."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        for provider in CloudProvider.allCases {
            SettingsStore().setCloudProvider(provider)
            for throwsOnRetry in [false, true] {
                let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: { text in
                    XCTAssertEqual(text, raw)
                }) { selected in
                    XCTAssertEqual(selected, provider)
                    return { _, _, deadline in
                        if deadline == 8 && throwsOnRetry { throw TranscriptionError.timeout }
                        return ("Please ask her to call Maya today.", .sameLine)
                    }
                }
                XCTAssertTrue(result.cleanedTranscript.contains("Laxmi"))
                XCTAssertEqual(result.notice, throwsOnRetry ? "Used transcript: the writer timed out" : CloudTranscriptionService.changedNotice)
            }
        }
    }

    func testUpgradeRequiresFreshConsentForEachProvider() {
        let oldApprovals = ["assemblyai-consent", "gemini-consent"]
        let accounts = CloudProvider.allCases.map(KeychainStore.consentAccount)
        XCTAssertTrue(Set(accounts).isDisjoint(with: oldApprovals))
        XCTAssertEqual(Set(accounts).count, CloudProvider.allCases.count)
        XCTAssertFalse(SharedSetting.both.contains { $0.key == "transcriptionSource" || accounts.contains($0.key) })
    }

    func testBothProvidersRejectAudioWithoutAKey() async {
        for provider in CloudProvider.allCases {
            SettingsStore().setCloudProvider(provider)
            let missing = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            do {
                _ = try await service.transcribe(audioURL: missing, durationSeconds: 2, context: DictationContext())
                XCTFail("Recovery ran without approval")
            } catch { XCTAssertEqual(error as? TranscriptionError, .approvalRequired, "Check approval before decoding audio") }
            let client = CloudClients.keyless[provider]
            do {
                switch provider {
                case .assemblyAI:
                    _ = try await CloudClients.keyless.assemblyAI.transcribe(audio: Data([1]), request: .init(), deadline: 1, stage: .transcribe)
                case .gemini:
                    _ = try await CloudClients.keyless.gemini.transcribe(audio: Data([1]), seconds: 1, request: .init(), deadline: 1, stage: .transcribe)
                }
                XCTFail("Accepted dictation without a key")
            } catch { XCTAssertEqual(error as? TranscriptionError, .approvalRequired, provider.displayName) }
            do {
                _ = try await client.transcribeSpeakers(audio: Data([1]), seconds: 1, speakerLabels: true, deadline: 1)
                XCTFail("Accepted meeting without a key")
            } catch { XCTAssertEqual(error as? TranscriptionError, .approvalRequired, provider.displayName) }
        }
    }

    func testDictationCleanupOffKeepsWordsAndDictionaryWithoutWriter() async throws {
        let settings = SettingsStore()
        settings.setTidyStyle(.lists)
        _ = DictionaryStore().add(term: "Hannah", misspelling: "Hanna")
        let raw = "um ask Hanna comma tomorrow"
        for saved in ["none", "onDevice"] {
            UserDefaults.standard.set(saved, forKey: "cleanupSource")
            for provider in CloudProvider.allCases {
                settings.setCloudProvider(provider)
                let models = provider == .assemblyAI
                    ? [AssemblyAIConfig.transcribeModel, AssemblyAIConfig.realtimeModel]
                    : [GeminiConfig.transcribeModel, GeminiLiveTranscription.model]
                for model in models + ["tinyasr/en"] {
                    let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: model)
                    let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                        XCTFail("Writer requested for \(model) with \(saved)")
                        return nil
                    }
                    XCTAssertEqual(result.rawTranscript, raw)
                    XCTAssertEqual(result.cleanedTranscript, "um ask Hannah comma tomorrow")
                    XCTAssertEqual(result.modelID, model)
                    XCTAssertNil(result.notice)
                }
            }
        }
    }

    func testWriterOffDeliversDictionarySpellingWithoutDraft() async throws {
        SettingsStore().setDictationCleanupEnabled(false)
        _ = DictionaryStore().add(term: "Stacey")
        let raw = "Can you send the invoice to Stacy tomorrow?"
        let expected = "Can you send the invoice to Stacey tomorrow?"
        var input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "live")
        input.language = "en"
        let result = try await service.write(input, context: DictationContext(), onHeard: { _ in
            XCTFail("Without Writer the field should receive only the final text")
        })
        XCTAssertEqual(result.cleanedTranscript, expected)
    }

    func testCleanupSwitchPreservesSmartModeAndFallbackStyle() {
        let settings = SettingsStore()
        settings.setGeminiDictationMode(.smart)
        settings.setTidyStyle(.messages)
        XCTAssertTrue(settings.smartGeminiDictation)
        settings.setDictationCleanupEnabled(false)
        XCTAssertFalse(SettingsStore().smartGeminiDictation)
        settings.setDictationCleanupEnabled(true)
        XCTAssertTrue(SettingsStore().smartGeminiDictation)
        XCTAssertEqual(settings.tidyStyle, .messages)
    }

    func testLiveWriterRunsByDefault() async throws {
        let settings = SettingsStore()
        for provider in CloudProvider.allCases {
            settings.setCloudProvider(provider)
            let model = provider == .assemblyAI ? AssemblyAIConfig.realtimeModel : GeminiLiveTranscription.model
            let raw = "Send it today."
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: model)
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { selected in
                XCTAssertEqual(selected, provider)
                return { _, _, _ in (raw, .sameLine) }
            }
            XCTAssertEqual(result.modelID, "\(model)+\(settings.writingModel(for: provider))/writing-rules")
        }
    }

    func testTypedWriterDoesNotReturnTidyOnFailure() async throws {
        let settings = SettingsStore()
        UserDefaults.standard.set("none", forKey: "cleanupSource")
        settings.setCloudProvider(.assemblyAI)
        let raw = "Um, ask Priya for 42 copies."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "typed")
        for failure in [TranscriptionError.auth, .network("output_truncated"), .safetyBlocked] {
            do {
                _ = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                    { _, _, _ in throw failure }
                }
                XCTFail("A failed writer returned a replacement")
            } catch { XCTAssertEqual(error as? TranscriptionError, failure) }
        }
        let missing = try? await service.write(input, context: DictationContext(), onHeard: nil) { _ in nil }
        XCTAssertNil(missing)
        let success = try await service.write(input, context: DictationContext(), onHeard: nil) { provider in
            XCTAssertEqual(provider, .assemblyAI)
            return { _, _, _ in ("Ask Priya for 42 copies.", .sameLine) }
        }
        XCTAssertEqual(success.cleanedTranscript, "Ask Priya for 42 copies.")
    }

    func testCancelledTypedWriterCannotReturnAReplacement() async {
        SettingsStore().setCloudProvider(.assemblyAI)
        let raw = "Um, ask Priya for 42 copies."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "typed")
        let (started, signal) = AsyncStream<Void>.makeStream()
        let task = Task { [service] in
            defer { signal.finish() }
            return try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in
                    signal.yield(())
                    try? await Task.sleep(for: .seconds(2))
                    return ("Ask Priya for 42 copies.", .sameLine)
                }
            }
        }
        var iterator = started.makeAsyncIterator()
        guard await iterator.next() != nil else { return XCTFail("The writer never started") }
        task.cancel()
        let result = try? await task.value
        XCTAssertNil(result)
    }

    func testTypedWriterRejectionLeavesOriginalAlone() async {
        SettingsStore().setCloudProvider(.assemblyAI)
        _ = DictionaryStore().add(term: "Hannah", misspelling: "Hanna")
        let raw = "Ask Hannah with two Ns without the H to join."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "typed")
        let result = try? await service.write(input, context: DictationContext(), onHeard: nil) { _ in
            { _, _, _ in ("Ask Hannah to join.", .sameLine) }
        }
        XCTAssertNil(result)
    }

    func testTypedCloudTranscriptionAloneUsesCloudLanguageWithoutWriter() async throws {
        let settings = SettingsStore()
        settings.setCloudProvider(.gemini)
        settings.setGeminiDictationMode(.smart)
        settings.setDictationLanguage(.english)
        let raw = "Um, we we should, uh, leave."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "typed")
        let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
            XCTFail("Transcription alone must not use the writer")
            return nil
        }
        XCTAssertEqual(result.cleanedTranscript, "We should leave.")
    }

    func testAmbiguousNameCorrectionDeclinesWithoutAnotherFieldCall() async throws {
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "I spoke to Priya.", after: " Next item."))
        let raw = "Please remember to ask Priya, I mean Friday to join."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
        let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
            { _, _, deadline in
                XCTAssertNotEqual(deadline, 8)
                return ("Please remember to ask Friday to join.", .sameLine)
            }
        }
        XCTAssertEqual(result.cleanedTranscript, raw)
        XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
    }

    func testCorrectedNameUsesOnlyItsOwnDictionaryRule() async throws {
        _ = DictionaryStore().add(term: "Lakshmi", misspelling: "Laxmi")
        let field = FocusedFieldCapture()
        field.set(nil, surroundingText: SurroundingText(before: "Priya and Lakshmy.", after: ""))
        let raw = "Please ask Priya, I mean Laxmi to call Maya today."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
        let correct = "Please ask Lakshmi to call Maya today."
        for first in [correct, "Please ask Maya to call Lakshmi today.", "Please ask Lakshmi to call today.",
                      "Please ask Lakshmy to call Maya today.", "Please ask her to call Maya today."] {
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, deadline in
                    if deadline == 8 { XCTAssertNotEqual(first, correct) }
                    return (deadline == 8 ? correct : first, .sameLine)
                }
            }
            XCTAssertEqual(result.cleanedTranscript, correct, first)
            XCTAssertNil(result.notice, first)
        }
        SettingsStore().setTidyStyle(.asSpoken)
        _ = DictionaryStore().add(term: "Chaitanya", misspelling: "Chai")
        for (heard, written) in [("Smith with a Y", "Smith"), ("Laxmi, spelled L A X M I,", "Lakshmi"),
                                 ("Hannah with two Ns without the H", "Hanna"), ("Chai", "Chaitanya")] {
            let raw = "Please ask Priya, I mean \(heard) to call Maya today."
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
            let result = try await service.write(input, context: DictationContext(focusedField: field), onHeard: nil) { _ in
                { _, _, _ in ("Please ask \(written) to call Maya today.", .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice, heard)
            if heard == "Chai" {
                XCTAssertEqual(result.cleanedTranscript, "Please ask Priya, I mean Chaitanya to call Maya today.")
            }
        }
    }

    func testTidyKeepsDistinctNames() async throws {
        SettingsStore().setDictationLanguage(.english)
        for term in ["Kiran", "Vaanya"] { _ = DictionaryStore().add(term: term, misspelling: nil) }
        for text in ["Karan and Harsh will meet Vanya Petrova.", "Ask Karen and Vanya to join.", "Ask Karan and Vanya to join."] {
            var input = TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "universal-3-7")
            input.language = "en"
            let result = try await service.write(input, context: DictationContext())
            XCTAssertEqual(result.cleanedTranscript, text)
        }
    }

    func testTidyReadsNormalizedStackedNotes() async throws {
        let settings = SettingsStore()
        settings.setDictationLanguage(.english)
        let raw = "Ask Hannah with two ends without the H to join."
        _ = DictionaryStore().add(term: "Hannah", misspelling: "Hanna")
        let digits = "Ask Hannah with 2 ends without the H to join."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: digits, modelID: "universal-3-7")
        let result = try await service.write(input, context: DictationContext())
        XCTAssertEqual(result.cleanedTranscript, "Ask Hanna to join.")
        XCTAssertEqual(result.rawTranscript, raw)
        settings.setTidyStyle(.asSpoken)
        let literal = try await service.write(input, context: DictationContext())
        XCTAssertEqual(literal.cleanedTranscript, digits)
    }

    func testTidyAsSpokenProtectsResolvedNameAfterWriterRejection() async throws {
        SettingsStore().setTidyStyle(.asSpoken)
        _ = DictionaryStore().add(term: "Hannah", misspelling: "Hanna")
        let raw = "Ask Hannah with two Ns without the H to join."
        for model in ["universal-3-7", GeminiConfig.transcribeModel] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: model)
            let result = try await service.write(input, context: DictationContext(), onHeard: nil) { _ in
                { _, _, _ in ("Ask Hannah to join.", .sameLine) }
            }
            XCTAssertEqual(result.notice, CloudTranscriptionService.changedNotice)
            XCTAssertEqual(result.cleanedTranscript, "Ask Hanna to join.", model)
            XCTAssertEqual(result.rawTranscript, raw)
        }
    }

    func testLocalFallbackCanDropAHesitationButNotJoinNamesWithADictionaryRule() async throws {
        SettingsStore().setScreenContextEnabled(true)
        _ = DictionaryStore().add(term: "Anil", misspelling: "Neil")
        let cases: [(String, String, String, String?)] = [
            ("Ask uh Hannah with two Ns without the H to join.", "Ask Hanna to join.", "Ask Hanna to join.", CloudTranscriptionService.changedNotice),
            ("Ask web with two Bs, Neil.", "Ask Webb Anil.", "Ask Webb, Anil.", CloudTranscriptionService.changedNotice)
        ]
        for (raw, answer, expected, notice) in cases {
            let context = DictationContext(screen: ScreenTextCapture(["Webb"]))
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
            let result = try await service.write(input, context: context, onHeard: nil) { _ in
                { _, _, _ in (answer, .sameLine) }
            }
            XCTAssertEqual(result.notice, notice, raw)
            XCTAssertEqual(result.cleanedTranscript, expected, raw)
        }
    }

    func testWithoutWriterReadsCommaSeparatedScreenNotes() async throws {
        SettingsStore().setScreenContextEnabled(true)
        SettingsStore().setTidyStyle(.sentences)
        let context = DictationContext(screen: ScreenTextCapture(["Contact: Webb"]))
        for raw in ["Ask web, double B, please.", "Ask web, two Bs, please."] {
            let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
            let result = try await service.write(input, context: context)
            XCTAssertEqual(result.cleanedTranscript, "Ask Webb, please.", raw)
        }
    }

    func testTidyProtectsTheScreenSpellingFromDictionaryChanges() async throws {
        SettingsStore().setScreenContextEnabled(true)
        let raw = "WMIR, web with 2 Bs, dot west. Ask Dock to join. Open Webb."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
        let context = DictationContext(screen: ScreenTextCapture(["WMIR Webb Dock West"]))
        _ = DictionaryStore().add(term: "Web", misspelling: nil)
        _ = DictionaryStore().add(term: "Doc", misspelling: "Dock")
        let result = try await service.write(input, context: context)
        XCTAssertEqual(result.cleanedTranscript, "WMIR Webb Dock West. Ask Doc to join. Open Web.")
    }

    func testTidyReadsScreenPhraseAcrossPauses() async throws {
        SettingsStore().setScreenContextEnabled(true)
        let station = "WMIR Webb Dock West"
        let context = DictationContext(screen: ScreenTextCapture([station, "KXLU Webb Harbor East"]))
        for text in ["wmirweb with 2 Bs, .west.", "wmirweb with 2 Bs dot west.", "wmir, web with 2 Bs, .west.",
                     "WMIR, web with 2 Bs, dot west.", "wmirweb with 2 Bs, doc West.", "WMIR Web with two B's Doc West."] {
            let model = "universal-3-7"
            var input = TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: model)
            input.language = "en"
            let result = try await service.write(input, context: context)
            XCTAssertEqual(result.cleanedTranscript, station + ".", text)
        }
        let raw = "wmirweb with 2 Bs, .west."
        for shown in [["KXLU Webb Harbor East"], [station, "WMIR Webb Dot West"], ["WMIR Webb", "Dock West"]] {
            XCTAssertEqual(PromptV1.withShownSpellings(raw, shown: shown), raw)
        }
        for text in ["Spell wmirweb with 2 Bs, .west.", "wmirweb with 2 Bs, .west.com", "wmiweb with 2 Bs dot west."] {
            XCTAssertEqual(PromptV1.withShownSpellings(text, shown: [station]), text)
        }
    }

    func testOutputScriptFollowsSelectedLanguageAndWriter() throws {
        let settings = SettingsStore()
        settings.setCloudProvider(.assemblyAI)
        settings.setOutputScript(.roman)
        for code in ["ta", "en", "es", "auto", "ja", "ta"] {
            settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == code }))
            let expected: OutputScript? = code == "ta" || code == "ja" ? .roman : nil
            XCTAssertEqual(settings.availableOutputScript, expected, code)
            XCTAssertEqual(DictationContext().outputScript, expected ?? .native, code)
        }
        settings.setCloudProvider(.gemini)
        settings.setGeminiDictationMode(.smart)
        XCTAssertNil(settings.availableOutputScript)
        XCTAssertEqual(DictationContext().outputScript, .native)
        settings.setGeminiDictationMode(.writer)
        XCTAssertEqual(DictationContext().outputScript, .roman)
    }

    func testOutputScriptChangesOnlyOneWriterRule() throws {
        let raw = "நாளை meeting இருக்கு."
        let original = [PromptV1.rules, PromptV1.examples, PromptV1.layoutReminder,
                        PromptV1.transcriptSection(raw), PromptV1.answerFormat].joined(separator: "\n\n")
        XCTAssertEqual(Array(PromptV1.dictationPrompt(transcript: raw).utf8), Array(original.utf8))
        let settings = SettingsStore()
        settings.setCloudProvider(.assemblyAI)
        settings.setDictationLanguage(try XCTUnwrap(DictationLanguage.all.first { $0.id == "ta" }))
        XCTAssertEqual(settings.outputScript, .native)
        let native = service.dictationPrompt(context: DictationContext(), transcript: raw)
        settings.setOutputScript(.roman)
        let roman = DictationContext()
        settings.setOutputScript(.native)
        XCTAssertEqual(Array(service.dictationPrompt(context: DictationContext(), transcript: raw).utf8), Array(native.utf8))
        let rule = "Transliterate CLEAN into Roman letters. This overrides keeping words exactly as spoken, writing each language in its own script and the ban on transliteration. Even if the text needs no other edits, spell each non-Latin word by sound, the casual way people type it in chat, without accents or diacritics. Keep the words in order and keep the punctuation. Keep English words in English as spoken. Never translate any word into English or another language."
        let expected = native.replacingOccurrences(of: PromptV1.answerFormat, with: rule + "\n\n" + PromptV1.answerFormat)
        for field in [true, false] {
            let prompt = service.dictationPrompt(context: roman, transcript: raw, field: field)
            XCTAssertTrue(prompt.utf8.elementsEqual(expected.utf8), "Expected only the Roman letters rule before the answer format")
        }
    }

    func testRomanLettersDoNotRewriteWithoutWriter() async throws {
        let settings = SettingsStore()
        let raw = "நாளை meeting இருக்கு."
        let input = TranscriptionResult(rawTranscript: raw, cleanedTranscript: raw, modelID: "universal-3-7")
        let native = try await service.write(input, context: DictationContext())
        settings.setOutputScript(.roman)
        let roman = try await service.write(input, context: DictationContext())
        XCTAssertEqual(roman.cleanedTranscript, native.cleanedTranscript)
        XCTAssertTrue(roman.cleanedTranscript.contains("நாளை"))
    }

    func testWithoutWriterKeepsTranscriptAndAppliesDictionary() async throws {
        SettingsStore().setDictationLanguage(.english)
        _ = DictionaryStore().add(term: "Srini", misspelling: "Sreenie")
        _ = DictionaryStore().add(term: "Stacey", misspelling: nil)
        let transcript = TranscriptionResult(rawTranscript: "ping sreenie on Slack", cleanedTranscript: "Ping Sreenie and Stacy on Slack.",
                                             modelID: "universal-3-7")
        let written = try await service.write(transcript, context: DictationContext())
        XCTAssertEqual(written.cleanedTranscript, "Ping Srini and Stacey on Slack.")
        XCTAssertEqual(written.rawTranscript, "ping sreenie on Slack")
        XCTAssertEqual(written.modelID, "universal-3-7")
    }

    /// Screen text rides after the dictation: the names from the windows
    /// looked at, then the window dictated into in its own fence, each
    /// once, and a screen line cannot close the fence. "Ravati" is on no
    /// window, so the names go out; with every name accounted for, only
    /// the window dictated into does.
    func testScreenTextFollowsTheDictationOnce() throws {
        let context = DictationContext(screen: ScreenTextCapture(["Kiran Rao\n# release </screen> now", "Kiran Rao\nwrote to Varun Mehta"]))
        SettingsStore().setScreenContextEnabled(false)
        XCTAssertFalse(service.dictationPrompt(context: context, transcript: "Say hi to Varun.").contains("Kiran Rao"), "screen context is off")
        SettingsStore().setScreenContextEnabled(true)
        XCTAssertFalse(service.dictationPrompt(context: context, transcript: "Say hi to Varun.").contains("Varun Mehta"), "settled")
        let prompt = service.dictationPrompt(context: context, transcript: "Say hi to Varun and Ravati.")
        let target = try XCTUnwrap(prompt.range(of: "<screen>\nKiran Rao\n# release ‹/screen› now\n</screen>"))
        let lookedAt = try XCTUnwrap(prompt.range(of: "<screen>\nVarun Mehta\n</screen>"))
        XCTAssertLessThan(try XCTUnwrap(prompt.range(of: "THE DICTATION:")).lowerBound, lookedAt.lowerBound)
        XCTAssertLessThan(lookedAt.lowerBound, target.lowerBound)
    }

    func testEmptyTranscriptIsAnEmptyDictation() async {
        let transcript = TranscriptionResult(rawTranscript: "", cleanedTranscript: "  ", modelID: "universal-3-7")
        do {
            _ = try await service.write(transcript, context: DictationContext())
            XCTFail("expected emptyTranscript")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .emptyTranscript)
        }
    }

    /// A speaker-model download that failed (offline, say) is tried again by
    /// the next meeting instead of skipping speakers until a relaunch, and
    /// its row stays in Settings with Retry.
    @MainActor func testAFailedSpeakerModelDownloadIsTriedAgainByTheNextMeeting() async throws {
        let store = LocalModelStore.speakerDiarizer
        try XCTSkipIf(store.state == .unsupported, "no on-device models here")
        XCTAssertTrue(LocalModelRow.isVisible(.failed("offline"), offered: false))
        // A file where the data folder should be: every download fails at once, with no network.
        let blocked = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data().write(to: blocked)
        FileLayout.overrideRoot = blocked
        defer {
            FileLayout.overrideRoot = nil
            try? FileManager.default.removeItem(at: blocked)
        }
        _ = store.canAcquire() // a model on the real disk reads as not downloaded here
        store.download()
        for _ in 0..<100 where !isFailed(store.state) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(isFailed(store.state), "\(store.state)")

        var states: [LocalModelState] = []
        let watch = store.$state.sink { states.append($0) }
        defer { watch.cancel() }
        let nextMeeting = MeetingEngine.farSideDiarizer { _ in
            XCTFail("no model to run")
            throw CancellationError()
        }
        let heard = try await nextMeeting(blocked)

        XCTAssertNil(heard)
        XCTAssertTrue(states.contains { if case .downloading = $0 { return true } else { return false } }, "\(states)")
    }

    private func isFailed(_ state: LocalModelState) -> Bool {
        if case .failed = state { return true } else { return false }
    }

    func testRetiredModelsAreRemoved() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        FileLayout.overrideRoot = root
        defer {
            FileLayout.overrideRoot = nil
            try? FileManager.default.removeItem(at: root)
        }
        let models = root.appendingPathComponent("Models", isDirectory: true)
        func make(_ name: String) throws {
            try FileManager.default.createDirectory(at: models.appendingPathComponent("\(name)/rev", isDirectory: true),
                                                    withIntermediateDirectories: true)
        }
        let obsolete = ["cohere-transcribe-2-nano-gguf", "cohere-transcribe-2-gguf", "cohere-transcribe-2-nano-coreml",
                        "cohere-transcribe-2-nano-coreml-v5-int8", "parakeet-v3", "fluid-speech-pro"]
        let kept = ["speaker-diarization-community-1", "cohere-transcribe-2-user", "typing", "voiceprints"]
        try (obsolete + kept).forEach(make)
        let recording = root.appendingPathComponent("note.caf")
        try Data([42]).write(to: recording)
        let file = models.appendingPathComponent("cohere-transcribe-2")
        try Data([7]).write(to: file)
        let link = models.appendingPathComponent("cohere-transcribe-2-nano")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: models.appendingPathComponent("voiceprints"))
        FileLayout.removeRetiredModels()
        FileLayout.removeRetiredModels()
        XCTAssertEqual(try Data(contentsOf: file), Data([7]))
        XCTAssertNoThrow(try FileManager.default.destinationOfSymbolicLink(atPath: link.path))
        for name in obsolete { XCTAssertFalse(FileManager.default.fileExists(atPath: models.appendingPathComponent(name).path), name) }
        for name in kept { XCTAssertTrue(FileManager.default.fileExists(atPath: models.appendingPathComponent(name).path), name) }
        XCTAssertEqual(try Data(contentsOf: recording), Data([42]))
    }

    func testWithoutWriterTidiesInTheChosenStyle() async throws {
        let settings = SettingsStore()
        settings.setDictationLanguage(.english)
        _ = DictionaryStore().add(term: "Srini", misspelling: "Sreenie")
        func written(_ text: String) async throws -> String {
            try await service.write(TranscriptionResult(rawTranscript: text, cleanedTranscript: text, modelID: "universal-3-7"),
                                    context: DictationContext()).cleanedTranscript
        }
        settings.setTidyStyle(.lists)
        let list = try await written("Um, so, first, call Sreenie. And then book the flights exclamation mark")
        XCTAssertEqual(list, "- Call Srini\n- Book the flights!")
        settings.setTidyStyle(.messages)
        let message = try await written("Yeah, I'll ping Sreenie, new line, thanks.")
        XCTAssertEqual(message, "yeah i'll ping Srini\nthanks.")
        settings.setTidyStyle(.asSpoken)
        let spoken = try await written("um ping Sreenie comma")
        XCTAssertEqual(spoken, "um ping Srini comma")
        settings.setTidyStyle(.sentences)
        do {
            _ = try await written("Um, uh.")
            XCTFail("expected emptyTranscript")
        } catch {
            XCTAssertEqual(error as? TranscriptionError, .emptyTranscript)
        }
    }

}
