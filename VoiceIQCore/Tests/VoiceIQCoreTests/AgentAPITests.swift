import XCTest
@testable import VoiceIQCore

/// The local API and MCP server coding agents read History and meetings through.
final class AgentAPITests: XCTestCase {
    private var root: URL!
    private var api: AgentAPI!
    private let key = "viq_test-key"
    private let older = MeetingID(), newer = MeetingID()

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("AgentAPITests-\(UUID().uuidString)")
        let history = try HistoryStore(databaseURL: root.appendingPathComponent("history.sqlite"))
        for (text, daysAgo) in [("Ship the beta on Friday", 10.0), ("Call the dentist", 1.0)] {
            var meta = SessionMeta(id: UUID(), startedAt: Date().addingTimeInterval(-daysAgo * 86_400), status: .inserted)
            meta.rawTranscript = text
            meta.targetAppName = "Slack"
            history.upsert(meta: meta, folder: root.appendingPathComponent(meta.id.uuidString))
        }

        let meetings = MeetingStore(root: root.appendingPathComponent("meetings"))
        var first = MeetingMeta(id: older, startedAt: Date(timeIntervalSinceNow: -7200), durationSeconds: 600, status: .done)
        first.speakerNames = ["s1": "Priya"]
        _ = try meetings.create(meta: first)
        try meetings.save(transcript: [
            TranscriptSegment(speaker: "you", text: "Where are we on pricing?", chunkIndex: 0, start: 3, end: 5),
            TranscriptSegment(speaker: "s1", text: "Pricing ships after the budget review.", chunkIndex: 0, start: 75, end: 80),
        ], id: older)
        try meetings.save(notes: MeetingNotes(title: "Pricing sync", summary: "Pricing waits for budget.", decisions: [],
                                              actions: [ActionItem(text: "Send the deck", owner: "Priya")], notes: []), id: older)
        try meetings.save(chat: [MeetingChatTurn(question: "Who sends the deck?", answer: "Priya.", model: "m")], id: older)
        _ = try meetings.create(meta: MeetingMeta(id: newer, startedAt: Date(timeIntervalSinceNow: -60), status: .recording))

        api = AgentAPI(key: key, library: AgentLibrary(history: history, meetings: meetings), version: "1.0",
                       activity: AgentActivityLog(file: logFile))
    }

    private var logFile: URL { root.appendingPathComponent("agent-activity.json") }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func get(_ path: String, query: [String: String] = [:], headers: [String: String]? = nil) -> AgentAPI.Response {
        api.respond(to: .init(method: "GET", path: path, query: query,
                              headers: headers ?? ["host": "127.0.0.1:47823", "authorization": "Bearer \(key)"], body: Data()))
    }

    private func rpc(_ method: String, _ params: [String: Any] = [:], id: Any? = 1) throws -> [String: Any] {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        if let id { message["id"] = id }
        let response = api.respond(to: .init(method: "POST", path: "/mcp", query: [:],
                                             headers: ["host": "localhost:47823", "authorization": "Bearer \(key)"],
                                             body: try JSONSerialization.data(withJSONObject: message)))
        XCTAssertEqual(response.status, 200)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: response.body) as? [String: Any])
    }

    private func toolText(_ name: String, _ arguments: [String: Any]) throws -> (text: String, isError: Bool) {
        let result = try XCTUnwrap(try rpc("tools/call", ["name": name, "arguments": arguments])["result"] as? [String: Any])
        let content = try XCTUnwrap(result["content"] as? [[String: Any]])
        return (try XCTUnwrap(content.first?["text"] as? String), result["isError"] as? Bool ?? false)
    }

    func testMeetingActivityIsCoarseAndClearable() throws {
        _ = get("/v1/health")
        _ = try toolText("list_dictations", [:])
        _ = try toolText("private-tool", [:])
        XCTAssertFalse(FileManager.default.fileExists(atPath: logFile.path))

        _ = get("/v1/meetings")
        _ = try toolText("list_meetings", ["query": "private-query"])
        _ = try toolText("get_meeting", ["id": older.uuid.uuidString])
        _ = get("/v1/meetings/private-id")
        _ = try toolText("list_meetings", ["folder": "private-folder"])
        _ = get("/v1/meetings", headers: ["host": "localhost:47823"])
        _ = api.respond(to: .init(method: "POST", path: "/mcp", query: [:], headers: [:], body: Data("secret".utf8)))

        let reopened = AgentActivityLog(file: logFile)
        let rows = try reopened.entries()
        XCTAssertEqual(rows.map(\.tool), [.mcp, .list, .list, .get, .get, .list, .list])
        XCTAssertEqual(rows.map(\.status), [.blocked, .blocked, .failed, .failed, .answered, .answered, .answered])
        XCTAssertEqual(rows.map(\.count), [0, 0, 0, 0, 1, 0, 2])
        let bytes = try Data(contentsOf: logFile)
        let objects = try XCTUnwrap(JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
        for object in objects { XCTAssertEqual(Set(object.keys), ["time", "tool", "count", "status"]) }
        for secret in [key, older.uuid.uuidString, "private-", "Priya", "Pricing", "secret"] {
            XCTAssertFalse(String(decoding: bytes, as: UTF8.self).contains(secret))
        }
        try reopened.clear()
        XCTAssertTrue(try api.activity.entries().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: logFile.path))
    }

    func testActivityKeepsNewestWithinBothLimits() throws {
        for limit in [16384, 256] {
            let activity = AgentActivityLog(file: logFile, byteLimit: limit)
            let server = AgentAPI(key: key, library: api.library, version: "1", activity: activity)
            for _ in 0..<105 {
                _ = server.respond(to: .init(method: "GET", path: "/v1/meetings", query: [:], headers: [:], body: Data()))
            }
            _ = server.respond(to: .init(method: "GET", path: "/v1/meetings/latest", query: [:], headers: [:], body: Data()))
            let rows = try activity.entries()
            XCTAssertEqual(rows.first?.tool, .get)
            XCTAssertEqual(rows.last?.tool, .list)
            if limit == 16384 { XCTAssertEqual(rows.count, 100) } else { XCTAssertLessThan(rows.count, 4) }
            XCTAssertLessThanOrEqual(try Data(contentsOf: logFile).count, limit)
            try activity.clear()
        }
    }

    func testOnlyKeyedLoopbackNonBrowserRequestsAreAnswered() {
        let good = ["host": "127.0.0.1:47823", "authorization": "Bearer \(key)"]
        XCTAssertEqual(get("/v1/health", headers: good).status, 200)
        XCTAssertEqual(get("/v1/health", headers: ["host": "127.0.0.1:47823"]).status, 401)
        XCTAssertEqual(get("/v1/health", headers: ["host": "127.0.0.1:47823", "authorization": "Bearer viq_test-kez"]).status, 401)
        // A page on a rebound host name, or any page at all, carries a foreign Host or an Origin.
        XCTAssertEqual(get("/v1/health", headers: good.merging(["host": "attacker.example:47823"]) { $1 }).status, 403)
        XCTAssertEqual(get("/v1/health", headers: good.merging(["origin": "http://127.0.0.1:47823"]) { $1 }).status, 403)
    }

    func testRESTListsDictationsSinceADayAndAMeetingAsMarkdown() throws {
        let day = Date().addingTimeInterval(-3 * 86_400).formatted(.iso8601.year().month().day())
        let dictations = try JSONSerialization.jsonObject(with: get("/v1/dictations", query: ["since": day]).body) as? [[String: Any]]
        XCTAssertEqual(dictations?.map { $0["text"] as? String }, ["Call the dentist"])
        XCTAssertEqual(get("/v1/dictations", query: ["since": "last week"]).status, 400)

        let markdown = String(decoding: get("/v1/meetings/\(older.uuid.uuidString.lowercased())", query: ["format": "markdown"]).body, as: UTF8.self)
        XCTAssertTrue(markdown.contains("[01:15] **Priya:** Pricing ships after the budget review."), markdown)
        XCTAssertTrue(markdown.contains("**Q:** Who sends the deck?"), markdown)
        XCTAssertEqual(get("/v1/meetings/\(UUID().uuidString)").status, 404)
    }

    func testMCPHandshakeAndToolList() throws {
        let initialize = try XCTUnwrap(try rpc("initialize", ["protocolVersion": "2025-06-18", "capabilities": [:]])["result"] as? [String: Any])
        XCTAssertEqual(initialize["protocolVersion"] as? String, "2025-06-18")
        XCTAssertNotNil((initialize["capabilities"] as? [String: Any])?["tools"])

        let notification = api.respond(to: .init(method: "POST", path: "/mcp", query: [:],
                                                 headers: ["host": "127.0.0.1:47823", "authorization": "Bearer \(key)"],
                                                 body: Data(#"{"jsonrpc":"2.0","method":"notifications/initialized"}"#.utf8)))
        XCTAssertEqual(notification.status, 202)
        XCTAssertTrue(notification.body.isEmpty)

        let tools = try XCTUnwrap((try rpc("tools/list")["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        XCTAssertEqual(tools.compactMap { $0["name"] as? String }, ["list_dictations", "list_meetings", "get_meeting"])
        XCTAssertEqual((try rpc("no/such")["error"] as? [String: Any])?["code"] as? Int, -32601)
    }

    func testMCPToolsSearchAndReadMeetings() throws {
        let all = try JSONSerialization.jsonObject(with: Data(try toolText("list_meetings", [:]).text.utf8)) as? [[String: Any]]
        XCTAssertEqual(all?.compactMap { $0["id"] as? String }, [newer.uuid.uuidString, older.uuid.uuidString])

        let hits = try JSONSerialization.jsonObject(with: Data(try toolText("list_meetings", ["query": "BUDGET"]).text.utf8)) as? [[String: Any]]
        XCTAssertEqual(hits?.count, 1)
        XCTAssertEqual(hits?.first?["title"] as? String, "Pricing sync")
        XCTAssertEqual(hits?.first?["speakers"] as? [String], ["You", "Priya"])
        XCTAssertEqual(hits?.first?["matches"] as? [String], ["[01:15] Priya: Pricing ships after the budget review."])

        let json = try toolText("get_meeting", ["id": older.uuid.uuidString, "format": "json"]).text
        let meeting = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let turns = try XCTUnwrap(meeting["transcript"] as? [[String: Any]])
        XCTAssertEqual(turns.map { $0["speaker"] as? String }, ["You", "Priya"])
        XCTAssertEqual(turns.last?["start"] as? Double, 75)
        XCTAssertEqual((meeting["chat"] as? [[String: Any]])?.first?["answer"] as? String, "Priya.")

        // Reading never changes the store, even a chat that no longer decodes.
        let chat = try XCTUnwrap(MeetingStore(root: root.appendingPathComponent("meetings")).folder(for: newer)).appendingPathComponent("chat.json")
        try Data("{".utf8).write(to: chat)
        let latest = try toolText("get_meeting", ["id": "latest"])
        XCTAssertTrue(latest.text.hasPrefix("Meeting id: \(newer.uuid.uuidString)"), latest.text)
        XCTAssertFalse(try toolText("get_meeting", ["id": "latest", "format": "json"]).isError)
        XCTAssertEqual(try String(contentsOf: chat, encoding: .utf8), "{")
        XCTAssertTrue(try toolText("get_meeting", ["id": "nope"]).isError)
    }

    func testMeetingsShowTheirFoldersAndFilterByOne() throws {
        let meetings = MeetingStore(root: root.appendingPathComponent("meetings"))
        let clients = try meetings.createFolder(named: "Clients"), sales = try meetings.createFolder(named: "Sales")
        let gone = try meetings.createFolder(named: "Old")
        try meetings.setFolderIDs([sales.id, gone.id, clients.id], for: older)
        try meetings.setFolderIDs([clients.id], for: newer)
        try meetings.deleteFolder(gone.id)

        func ids(_ arguments: [String: Any]) throws -> [String]? {
            let list = try JSONSerialization.jsonObject(with: Data(try toolText("list_meetings", arguments).text.utf8)) as? [[String: Any]]
            return list?.compactMap { $0["id"] as? String }
        }
        XCTAssertEqual(try ids(["folder": "sales"]), [older.uuid.uuidString])
        XCTAssertEqual(try ids(["folder": clients.id.uuidString]), [newer.uuid.uuidString, older.uuid.uuidString])
        XCTAssertEqual(try ids(["folder": "Clients", "query": "budget"]), [older.uuid.uuidString])
        let unknown = try toolText("list_meetings", ["folder": "Old"])
        XCTAssertTrue(unknown.isError)
        XCTAssertTrue(unknown.text.contains("Clients, Sales"), unknown.text)
        // An id wins over a folder whose name is that id.
        try meetings.createFolder(named: sales.id.uuidString)
        XCTAssertEqual(try ids(["folder": sales.id.uuidString]), [older.uuid.uuidString])

        // A deleted folder no longer shows; the rest show by name.
        let json = try toolText("get_meeting", ["id": older.uuid.uuidString, "format": "json"]).text
        let meeting = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual((meeting["meeting"] as? [String: Any])?["folders"] as? [String], ["Clients", "Sales"])
        XCTAssertTrue(try toolText("get_meeting", ["id": older.uuid.uuidString]).text.contains("Folders: Clients, Sales\n"))

        let rest = try JSONSerialization.jsonObject(with: get("/v1/meetings", query: ["folder": "SALES"]).body) as? [[String: Any]]
        XCTAssertEqual(rest?.compactMap { $0["id"] as? String }, [older.uuid.uuidString])
        XCTAssertEqual(get("/v1/meetings", query: ["folder": "nope"]).status, 404)
    }

    func testGetMeetingReadsOnlyTheTurnsInATimeRange() throws {
        let meetings = MeetingStore(root: root.appendingPathComponent("meetings"))
        let long = MeetingID()
        var meta = MeetingMeta(id: long, startedAt: Date(timeIntervalSinceNow: -9000), durationSeconds: 3730, status: .done)
        meta.speakerNames = ["s1": "Priya"]
        _ = try meetings.create(meta: meta)
        try meetings.save(transcript: [
            TranscriptSegment(speaker: "you", text: "We start with the roadmap.", chunkIndex: 0, start: 0, end: 50),
            TranscriptSegment(speaker: "s1", text: "Budget first, then hiring.", chunkIndex: 0, start: 55, end: 130),
            TranscriptSegment(speaker: "you", text: "Hiring waits for May.", chunkIndex: 0, start: 130, end: 200),
            TranscriptSegment(speaker: "s1", text: "Then the launch.", chunkIndex: 0, start: 300, end: 320),
            TranscriptSegment(speaker: "you", text: "One more thing after the hour.", chunkIndex: 1, start: 3700, end: 3720),
        ], id: long)
        try meetings.save(notes: MeetingNotes(title: "Planning", summary: "Budget, hiring and launch.", decisions: [],
                                              actions: [], notes: []), id: long)
        let id = long.uuid.uuidString

        // A turn that started before from but runs past it is kept whole; one starting at to is not.
        let middle = try toolText("get_meeting", ["id": id, "from": "2:00", "to": "05:00"])
        XCTAssertFalse(middle.isError)
        XCTAssertTrue(middle.text.contains("Transcript shown: 02:00 to 05:00 only\n"), middle.text)
        XCTAssertTrue(middle.text.contains("## Transcript (02:00 to 05:00)"), middle.text)
        XCTAssertTrue(middle.text.contains("[00:55] **Priya:** Budget first, then hiring."), middle.text)
        XCTAssertTrue(middle.text.contains("[02:10] **You:** Hiring waits for May."), middle.text)
        XCTAssertFalse(middle.text.contains("roadmap") || middle.text.contains("Then the launch") || middle.text.contains("after the hour"), middle.text)
        XCTAssertTrue(middle.text.contains("## Summary\nBudget, hiring and launch."), middle.text)

        let late = try toolText("get_meeting", ["id": id, "from": "1:00:00"]).text
        XCTAssertTrue(late.contains("## Transcript (from 1:00:00 on)\n\n[1:01:40] **You:** One more thing after the hour."), late)
        XCTAssertFalse(late.contains("Then the launch."), late)

        let early = try XCTUnwrap(JSONSerialization.jsonObject(with: get("/v1/meetings/\(id)", query: ["to": "0:30"]).body) as? [String: Any])
        XCTAssertEqual(early["range"] as? String, "up to 00:30")
        XCTAssertEqual((early["transcript"] as? [[String: Any]])?.compactMap { $0["text"] as? String }, ["We start with the roadmap."])
        let whole = try XCTUnwrap(JSONSerialization.jsonObject(with: get("/v1/meetings/\(id)").body) as? [String: Any])
        XCTAssertNil(whole["range"])
        XCTAssertEqual((whole["transcript"] as? [[String: Any]])?.count, 5)

        for bad: [String: Any] in [["from": "90"], ["to": "1:75"], ["to": "1:5"], ["from": "1:5:00"], ["from": "ten past"], ["from": 90], ["from": "5:00", "to": "2:00"]] {
            let answer = try toolText("get_meeting", bad.merging(["id": id]) { $1 })
            XCTAssertTrue(answer.isError, "\(bad)")
        }
        XCTAssertTrue(try toolText("get_meeting", ["id": id, "from": "90"]).text.contains("mm:ss or h:mm:ss"))
        let rejected = get("/v1/meetings/\(id)", query: ["from": "-1:00", "format": "markdown"])
        XCTAssertEqual(rejected.status, 400)
        XCTAssertTrue(String(decoding: rejected.body, as: UTF8.self).contains("mm:ss or h:mm:ss"))

        // Strict tool callers send null for an argument they leave out.
        let nulls = try toolText("get_meeting", ["id": id, "from": NSNull(), "to": "0:30"])
        XCTAssertFalse(nulls.isError, nulls.text)
        XCTAssertTrue(nulls.text.contains("## Transcript (up to 00:30)"), nulls.text)

        // A transcript without times cannot be cut; it comes whole, saying why, rather than empty.
        let untimed = MeetingID()
        _ = try meetings.create(meta: MeetingMeta(id: untimed, startedAt: Date(timeIntervalSinceNow: -20000), durationSeconds: 600, status: .done))
        try meetings.save(transcript: [TranscriptSegment(speaker: "you", text: "Imported without times.", chunkIndex: 0)], id: untimed)
        let imported = try toolText("get_meeting", ["id": untimed.uuid.uuidString, "from": "1:00"]).text
        XCTAssertTrue(imported.contains("Imported without times."), imported)
        XCTAssertTrue(imported.contains("this transcript has no times; leave out from and to"), imported)
        let importedJSON = try XCTUnwrap(JSONSerialization.jsonObject(
            with: get("/v1/meetings/\(untimed.uuid.uuidString)", query: ["to": "5:00"]).body) as? [String: Any])
        XCTAssertEqual((importedJSON["transcript"] as? [[String: Any]])?.count, 1)
    }

    func testParseWaitsForTheWholeBody() {
        let head = "POST /mcp?x=1 HTTP/1.1\r\nHost: 127.0.0.1:47823\r\nContent-Length: 4\r\n\r\n"
        XCTAssertEqual(AgentAPI.parse(Data((head + "ab").utf8)), .incomplete)
        guard case .complete(let request) = AgentAPI.parse(Data((head + "abcd").utf8)) else { return XCTFail("not parsed") }
        XCTAssertEqual(request.path, "/mcp")
        XCTAssertEqual(request.query, ["x": "1"])
        XCTAssertEqual(request.headers["host"], "127.0.0.1:47823")
        XCTAssertEqual(request.body, Data("abcd".utf8))
        guard case .invalid(let chunked) = AgentAPI.parse(Data("POST /mcp HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n".utf8)) else {
            return XCTFail("chunked accepted")
        }
        XCTAssertEqual(chunked.status, 411)
    }
}
