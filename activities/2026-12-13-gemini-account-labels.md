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
