# Gemini accounts in setup and Settings

The deferred review of #352 found three places where the account shown or
selected could differ from the account the user intended. The two app checks
below reproduced on `00498107` with synthetic keys. Repeat only in verified
Mac test mode or a disposable iPhone simulator with sync disabled.

- Mac: start with only a Gemini key and Gemini selected. Open
  `voiceiq://onboarding/1`. The AssemblyAI page used to offer **Use a
  different key** for Gemini. Expect a Gemini confirmation with **Continue**
  and no replacement field. Replace Gemini keys in Settings → Advanced,
  where the Gemini validator handles them.
- iPhone: explicitly select AssemblyAI, seed a stored Gemini key without
  consent and relaunch. Under Speech model, choose **Review and use**, then
  **Agree and use Gemini**. Expect **In use** and `cloudProvider=gemini`.
  The old build showed **Saved** and kept `assemblyai`.
- For provider labels, run `swift test --package-path VoiceIQCore --filter
  testOpenProviderLabelsFollowSwitchAndSyncedKey`. On `b63452d3` the open
  view still read AssemblyAI after switching to Gemini. Check Notes and Privacy
  with two keyless providers, and the on-device fallback text with two
  keyed providers and the selected model missing.

On `44a8d71a` the label test passed. The signed Mac app confirmed Gemini
without offering an AssemblyAI field. The iPhone 17 simulator persisted
Gemini after consent and updated all three labels without a restart.

## A new account gets a fresh retry timer

The #387 review found that a provider switch woke meetings but left the old
timer running. On `06bbb1db`, `testUsableServiceCancelsOldMeetingRetryAndRestartsAtFiveMinutes`
found the timer still active and the next delay at 600 seconds instead of
300. With a usable key, a service change now cancels the timer and resets
the delay. A timer firing on its own keeps the exponential backoff.

## Retrying consent on iPhone

On `695fe0b2`, the iPhone 17 simulator returned `errSecNotAvailable` on
the first Gemini consent write only. With a stored, unapproved dummy key,
**Review and use** → **Agree and use Gemini** showed an error. Repeating
both taps on the same card selected Gemini but kept the red error under
**In use**. Clear the previous message before each attempt so a new failure
or a save notice can still appear.
