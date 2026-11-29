# 2026-11-29: test mode leaves coding agents' configs alone

## What happened

While capturing screens for #199–#204, an isolated test copy on the Mac mini turned on coding agent access. That wrote a VoiceiQ entry into the machine's real `~/.claude.json`, `~/.codex/config.toml` and `~/.config/amp/settings.json`. The redesign thread reverted all three and checked them. Test mode keeps the data folder, iCloud and Keychain keys separate, but these configs live in the real home folder, so nothing kept them out.

## Decision

- **AGENTS.md:** a test copy or test run never turns on agent access. The rule also says how to clean up if one does.
- **In code:** when `DebugDataFolder` or `DebugDisableCloudSync` is set, `AgentServer.syncClients` returns without touching any agent config. This covers adding, updating and removing. Every config write goes through that function: the switch, Set Up, Remove and a new key.
- **What still works:** the local server runs, so a test can still call it with the copied key.
- **In Settings:** Advanced › Coding agents says "Test mode: VoiceiQ doesn't change Claude Code, Codex or Amp settings." in place of the per-agent rows.

## Verification

CI builds the Mac app and runs the VoiceIQCore tests. Fable 5.2 reviews the change. I haven't run the change in the installed app.
