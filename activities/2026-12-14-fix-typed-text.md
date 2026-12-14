# Fix typed text, 2026-12-14

Hex’s Typed Text shortcut inspired this action. VoiceiQ uses the existing writer and a single paste so the target app handles undo. The recorder now supports an unassigned shortcut. `FixTypedTextTests` covers reset, secure input and field roles.

On `5a74edd6`, the signed Mac app in test mode corrected synthetic text in TextEdit without a cloud call. ⌘Z restored the original, and Reset unbound the shortcut. The 0.18.0 rebase uses the mic key’s shared shortcut lookup and checks for conflicts on reset as well as recording.
