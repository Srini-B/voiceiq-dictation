import AppKit
import SwiftUI
import VoiceIQCore

/// Settings › Advanced › Coding agents: the switch for `AgentServer` and the
/// setup each agent needs, with the access key already filled in.
struct AgentAccessSection: View {
    private let settings = SettingsStore()
    @State private var enabled = SettingsStore().agentAccessEnabled
    @State private var state = AgentServer.shared.state
    @State private var copied: String?
    @State private var confirmingNewKey = false
    @State private var newKeyFailed = false
    @State private var statuses: [AgentClient: AgentClient.Status] = [:]

    var body: some View {
        Section {
            Toggle("Let coding agents read History and meetings", isOn: $enabled)
                .onChange(of: enabled) { _, on in settings.setAgentAccessEnabled(on) }
                // The switch is saved in the real settings: the next normal launch would act on it.
                .disabled(!AgentServer.writesAgentConfigs)
            LabeledContent("Status") {
                Text(status).foregroundStyle(isFailed ? VoiceIQUI.Colors.error : VQ.Colors.muted)
            }
            if !AgentServer.writesAgentConfigs {
                Text("Test mode: VoiceiQ doesn't change Claude Code, Codex or Amp settings, and this switch is locked."
                     + (FileLayout.testDataFolder != nil ? " The local server doesn't start with a test data folder." : ""))
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VQ.Colors.muted)
            } else if enabled {
                ForEach(AgentClient.allCases) { client in
                    LabeledContent(client.name) {
                        HStack {
                            Text(Self.describe(statuses[client])).foregroundStyle(VQ.Colors.muted)
                            switch statuses[client] {
                            case .notSetUp: Button("Set Up") { change(client, add: true) }
                            case .needsUpdate: Button("Update") { change(client, add: true) }
                            case .setUp: Button("Remove") { change(client, add: false) }
                            default: EmptyView()
                            }
                        }
                    }
                }
                HStack {
                    copyButton("Copy for Other Tools", "MCP JSON") { key in
                        """
                        {
                          "mcpServers": {
                            "voiceiq": {
                              "type": "http",
                              "url": "\(AgentAPI.mcpURL)",
                              "headers": { "Authorization": "Bearer \(key)" }
                            }
                          }
                        }
                        """
                    }
                    copyButton("Copy Key", "access key") { $0 }
                    Spacer()
                    Button("New Key…") { confirmingNewKey = true }
                        .confirmationDialog("Make a new access key? Claude Code, Codex and Amp get it here; other tools stop working until you set them up again.",
                                            isPresented: $confirmingNewKey) {
                            Button("Make New Key", role: .destructive) {
                                newKeyFailed = AgentServer.resetAccessKey() == nil
                                copied = nil
                            }
                        }
                        .alert("Couldn't make a new key", isPresented: $newKeyFailed) {} message: {
                            Text("VoiceiQ couldn't save a new key to your Keychain, so the old key still works.")
                        }
                }
                Text(copied.map { "Copied the \($0)." } ?? "VoiceiQ adds itself to Claude Code, Codex and Amp when they're on this Mac, and keeps their key current. For Cursor, Gemini CLI and others, merge the copied JSON into their MCP settings.")
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VQ.Colors.muted)
                Link("Tools, routes and security", destination: URL(string: "https://github.com/Srini-B/voiceiq-dictation/blob/main/docs/AGENT_ACCESS.md")!)
                    .font(VoiceIQUI.TypeScale.labelSmall())
                    .foregroundStyle(VQ.Colors.accent)
                    .tint(VQ.Colors.accent)
            }
            MeetingAccessHistory()
        } header: {
            Text("Coding agents")
                .font(VoiceIQUI.TypeScale.labelSmall())
        } footer: {
            Text("Claude Code, Codex, Amp and other tools on this Mac can list and search your dictations and meetings, including the ones synced from your iPhone, and read a meeting's notes, transcript and questions. They can't change or delete anything. VoiceiQ answers only on 127.0.0.1, only while this is on, and only to requests carrying the access key, which stays in your Keychain and in the agents you give it to. Anything an agent reads goes to that agent's AI provider.")
                .font(GTFont.flex(VQ.TypeScale.meta.size, weight: VQ.TypeScale.meta.weight))
                .foregroundStyle(VQ.Colors.muted)
        }
        .onReceive(NotificationCenter.default.publisher(for: .gtAgentServerStateDidChange)) { _ in
            state = AgentServer.shared.state
            refreshStatuses()
        }
        .onAppear {
            state = AgentServer.shared.state
            refreshStatuses()
        }
    }

    private var isFailed: Bool {
        if case .failed = state { return true }
        return false
    }

    private var status: String {
        switch state {
        case .off: "Off"
        case .starting: "Starting…"
        case .listening: "On at \(AgentAPI.mcpURL), this Mac only"
        case .failed(let reason): reason
        }
    }

    private static func describe(_ status: AgentClient.Status?) -> String {
        switch status {
        case nil: ""
        case .notInstalled: "Not found on this Mac"
        case .notSetUp: "Not set up"
        case .setUp: "Set up"
        case .needsUpdate: "Has an old key"
        case .otherServer: "Has another server named voiceiq"
        case .unreadable: "Can't edit its settings file safely; copy the JSON instead"
        }
    }

    /// Reads each agent's config off the main thread: `~/.claude.json` can be large.
    private func refreshStatuses() {
        guard AgentServer.writesAgentConfigs else { return }
        Task {
            statuses = await Task.detached(priority: .userInitiated) {
                let key = AgentServer.accessKey() ?? ""
                let home = FileManager.default.homeDirectoryForCurrentUser
                return Dictionary(uniqueKeysWithValues: AgentClient.allCases.map { ($0, $0.status(key: key, home: home)) })
            }.value
        }
    }

    /// Set Up and Update add the agent back to the ones VoiceiQ keeps current; Remove takes it out of them.
    private func change(_ client: AgentClient, add: Bool) {
        var removed = settings.agentAccessRemovedClients
        if add { removed.remove(client.rawValue) } else { removed.insert(client.rawValue) }
        settings.setAgentAccessRemovedClients(removed)
        AgentServer.shared.syncClientsNow()
    }

    private func copyButton(_ title: String, _ what: String, _ text: @escaping (String) -> String) -> some View {
        Button(title) {
            guard let key = AgentServer.accessKey() else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text(key), forType: .string)
            copied = what
        }
        .help("Copy the \(what)")
    }
}

private struct MeetingAccessHistory: View {
    private let log = AgentServer.shared.activity
    @State private var entries: [AgentActivityLog.Entry] = []
    @State private var error: String?

    var body: some View {
        DisclosureGroup("Meeting activity") {
            if let error {
                Text(error).foregroundStyle(VoiceIQUI.Colors.error)
            } else if entries.isEmpty {
                Text("No meeting requests logged.").foregroundStyle(VQ.Colors.muted)
            } else {
                ScrollView {
                    LazyVStack(spacing: VoiceIQUI.Spacing.xs) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                            HStack {
                                Text(entry.time.formatted(date: .abbreviated, time: .standard))
                                    .foregroundStyle(VQ.Colors.muted)
                                Text(entry.tool.rawValue)
                                Spacer()
                                switch entry.status {
                                case .blocked: Text("Blocked")
                                case .failed: Text("Failed")
                                case .answered: Text(entry.count == 1 ? "1 result" : "\(entry.count) results")
                                }
                            }
                        }
                    }
                }
                .frame(maxHeight: 180)
            }
            HStack {
                Text("Only on this Mac. No search terms, names or meeting content.")
                    .font(VoiceIQUI.TypeScale.labelSmall()).foregroundStyle(VQ.Colors.muted)
                Spacer()
                Button("Clear Log", role: .destructive) {
                    do {
                        try log.clear()
                        refresh()
                    } catch { self.error = "Couldn't clear meeting activity." }
                }
                .disabled(entries.isEmpty && error == nil)
            }
        }
        .onAppear { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: AgentActivityLog.changed)) { _ in refresh() }
    }

    private func refresh() {
        do {
            entries = try log.entries()
            error = nil
        } catch { self.error = "Couldn't read meeting activity." }
    }
}
