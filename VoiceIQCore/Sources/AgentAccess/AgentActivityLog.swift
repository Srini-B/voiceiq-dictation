import Foundation
import os

public final class AgentActivityLog: Sendable {
    public enum Tool: String, Codable, Sendable {
        case list = "list_meetings", get = "get_meeting", mcp = "MCP"
    }

    public enum Status: String, Codable, Sendable {
        case answered, blocked, failed
    }

    public struct Entry: Codable, Equatable, Sendable {
        public let time: Date
        public let tool: Tool
        public let count: Int
        public let status: Status
    }

    public static let changed = Notification.Name("io.blue.voiceiq.agent-activity")
    private let queue = DispatchQueue(label: "io.blue.voiceiq.agent-activity")
    private let file: URL
    private let byteLimit: Int

    init(file: URL, byteLimit: Int = 8192) {
        self.file = file
        self.byteLimit = byteLimit
    }

    public func entries() throws -> [Entry] {
        try queue.sync { try read() }
    }

    private func read() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        let data = try Data(contentsOf: file)
        return try JSONDecoder().decode([Entry].self, from: data)
    }

    func record(_ tool: Tool, _ status: Status, count: Int = 0) {
        do {
            try queue.sync {
                let entry = Entry(time: Date(), tool: tool, count: count, status: status)
                var entries = [entry] + Array((try read()).prefix(99))
                let encoder = JSONEncoder()
                var data = try encoder.encode(entries)
                while data.count > byteLimit && !entries.isEmpty {
                    entries.removeLast()
                    data = try encoder.encode(entries)
                }
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
            }
            DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
        } catch {
            Log.session.error("Could not save coding agent activity")
        }
    }

    public func clear() throws {
        try queue.sync {
            if FileManager.default.fileExists(atPath: file.path) { try FileManager.default.removeItem(at: file) }
        }
    }
}
