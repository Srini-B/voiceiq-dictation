# 2026-11-29: test mode leaves coding agents' configs alone

## What happened

While capturing screens for #199–#204, an isolated test copy on the Mac mini turned on coding agent access. That wrote a VoiceiQ entry into the machine's real `~/.claude.json`, `~/.codex/config.toml` and `~/.config/amp/settings.json`. The redesign thread reverted all three and checked them. Test mode keeps the data folder, iCloud and Keychain keys separate, but these configs live in the real home folder, so nothing kept them out.

## Decision

- **AGENTS.md:** a test copy or test run never turns on agent access. The rule also says how to clean up if one does.
- **In code:** when `DebugDataFolder` or `DebugDisableCloudSync` is set, `AgentServer.syncClients` returns without touching any agent config. This covers adding, updating and removing. Every config write goes through that function: the switch, Set Up, Remove and a new key.
- **The server:** with only `DebugDisableCloudSync` set, the local server still runs with the real access key. With `DebugDataFolder` set it doesn't start, which was already the case before this change.
- **In Settings:** Advanced › Coding agents says "Test mode: VoiceiQ doesn't change Claude Code, Codex or Amp settings." in place of the per-agent rows, the copy buttons and New Key…. Hiding New Key… matters: with only `DebugDisableCloudSync` set, the access key is the owner's real one.

## Verification

CI builds the Mac app and the iOS app and runs the VoiceIQCore tests. `testTestModeTurnsOffAgentConfigWrites` covers the test-mode check, `writesAgentConfigs`; it doesn't drive `syncClients` itself.

Fable 5.2 reviewed it twice: 88, then 92 with no High or Medium. What changed after the reviews:
- `AgentClient.install` and `remove` became internal, so only `syncClients` can write the configs.
- The switch is locked in test mode, because it is saved in the real settings.
- The cleanup rule removes the `voiceiq` entry instead of restoring the backup, which is overwritten on every change.
- Settings says why the server is off when there's a test data folder.

I haven't run the change in the installed app.
