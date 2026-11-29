# 2026-11-29: AssemblyAI key optional, on-device dictation without one

## Why

App Review rejected App Store version 0.5.10 under 3.1.1: the reviewer read
the AssemblyAI key as unlocking features that no In-App Purchase sells. The
Space decided, for cyron, to make VoiceiQ fully usable with no key: on-device
dictation is the default while no key is stored, the key becomes "Use your own
AssemblyAI account (optional)", and the iPhone asks for consent before any data
goes to AssemblyAI (5.1.1/5.1.2). Research: the "BYOK and App Review" artifact
in the Space.

## What changed

- `SettingsStore.dictationSource`: an unchosen source is AssemblyAI with a key
  stored and On device without one. A stored choice is kept. With a key,
  nothing changes, so cyron's AssemblyAI default stays.
- iPhone Settings › Speech model (was API key): the on-device card (download,
  progress, Ready) while no key is stored, then the optional AssemblyAI card.
  Saving a key shows `AssemblyAIConsentSheet` first.
- Consent is per device and gates the key itself: `KeychainStore.loadAPIKey()`
  returns nil on the iPhone and iPad until the user agreed there, so a key
  synced from the Mac (PR #186, iCloud Keychain) sends nothing until "Review
  and use". Keys saved on the device by earlier builds keep working.
- Notes without a key: a plain card above the recorder with "Add your
  AssemblyAI key". Meeting failure text names the account, not a missing
  "API key".
- Banners, the keyboard's refusal text, privacy rows and footers no longer
  say a key is required.
- Mac: menu bar status, first-run gating (`DictationRoute.isAvailable`) and
  the Advanced pane's key section say the key is optional.

## Not changed

Meetings still need AssemblyAI. The Mac does not ask for consent: it ships by
direct download, outside App Review.

## Follow-up: Mac first-run key step

The release's pass 1 on a signed build of main found the Mac first-run window
still opening with "Bring your own key." It now reads "Use your own AssemblyAI
account (optional)", says dictation works on the Mac without a key, and
"Skip, dictate on device" starts the free model's download.

## Follow-up: writing rules default

The release's pass 1 found Settings › Dictation › Writing rules still showing
AssemblyAI with no key, and saying on-device transcripts go to AssemblyAI.
Nothing was sent (the writer already skipped without a key), but the text was
wrong. An unchosen writing source now follows the key like the dictation
source: AssemblyAI with a key in use, Off (tidied on the device) without one.
The Off footer mentions the AssemblyAI audio fallback only with a key.
