# Drafts and final text, 2026-12-28

Cyron saw “Kept as heard” and a disappearing underline when starting the
next recording. [PR #482](https://github.com/Srini-B/voiceiq-dictation/pull/482)
separates three cases:

- A writer can change a name or meaning, reject a key, time out or be
  unavailable. Keep the fidelity checks. The validated answer or locally
  tidied transcript is the final result. Save the writer warning independently
  of whether the field took that result. Smart returns one edited transcript;
  don't request another or bring back speech the user cleared.
- A fast reply could beat the draft, a newer recording could take its
  progress indicator, and an older reply could replace Paste last. Give
  each result its own underlined preview and completion, even if unchanged.
  Order initial placement and Paste last by speech, swaps by readiness.
- The field can reject, alter or hide a write. The Mac mirrors the draft
  above the pill in places such as [Spark](2026-12-03-spark-no-draft.md)
  where the caret can't locate it for a swap. On iPhone, show the preview
  in the keyboard even if the field can't take marked text. Keep the final
  in History rather than risk replaying an uncertain write, replacing an
  edit or following focus into a lookalike. Recovered results require an
  explicit Paste last. See [the lifecycle](../docs/design/architecture.md)
  and [keyboard delivery](../docs/IOS.md#where-the-text-lands).

## Checks before merge

- Controlled responses only. The reverse-order test on main returned the
  first dictation from Paste last instead of the second. It passed on the
  branch. The tests also cover identical answers while recording again,
  writer refusal versus timeout on both providers, Smart, cancellation,
  selection changes, and the no-swap policy for Spark variants and Slack.
- On the Mac mini, the signed and notarized build at `9ed0bc4e` passed
  Gatekeeper and launched in isolated test mode. Virtual display creation
  failed (mirroring 1001). Finder retained focus, so the test sent no
  global input. There was no Mac editor or signed-in Spark run. The runner
  restored the installed build and settings. No Safari or paid writer runs.
- On the iOS Simulator at `9ed0bc4e`, the app and keyboard in a native
  FieldZoo input replaced “so this is what i said” with “so this is what
  I wrote.” The field confirmed the write in 90 ms. The final appeared
  before Undo. Direct keyboard probes finished in both orders, each with
  two visible final labels and the same single “Hi First final. Second
  final.” (69 and 73 ms checks). Hosted Release keyboard tests: 141 passed,
  one skipped. These are Simulator results, not a physical iPhone.
- The cold and warm app paths in FieldZoo's Quill editor both finished
  with one “Hi so this is what I wrote.” and Final before Undo (88 and
  67 ms). A separate unchanged “Same.” probe showed only a warning:
  the field's first cursor report arrived 15 ms after the return move,
  indistinguishable from a stale copy. Show the final without a checkmark
  before explaining the uncertainty. Keep Undo disabled. A manual “!”
  survived and a focus change left the new document untouched.
- [The inline review](https://github.com/Srini-B/voiceiq-dictation/pull/482#discussion_r5073617722)
  found that offering an older pending delivery could override Paste last.
  Read speech order directly from the saved snapshot. Route the older offer
  to History without marking it inserted when the newer one is pasted.
- First Neon pass on `a31e2391`: 76/100. Fixed the hidden-context cursor
  probe, nil input session, selection fallback, refusal reporting, preview
  whitespace, pill layout and cancellation. Cost: 249,348 input, 77,058
  output (72,671 thinking), 962,824 cache reads. Weekly remaining 100% to
  98%, five-hour remaining 98% to 91%.
- On `43cb982b` the Simulator's native mic started again 709 ms after
  the first underline. With identical controlled replies, the first
  checked “Final: Same.” appeared while recording two was open, then the
  second after Stop. Host checks took 65 and 63 ms. One field, “Same.
  Same.”, caret 11, no mark. On Quill an unchanged swap was unconfirmed
  even with longer waits. The strip showed the final without a checkmark,
  then the warning. The next draft stayed in the strip and its single
  final insert was confirmed. After a restart, a pending older offer
  typed nothing and a real Paste last tap inserted only “Newer result.”
- Second Neon pass on `43cb982b`: 74/100. A missing system-wide focus
  answer can now use the app's own focused control. A PID alone cannot
  distinguish two fields, so an unidentifiable target still requires an
  explicit paste. Fixed the extra right step after a refused plain insert
  and cleared stale Undo before verification. Cost: 235,774 input, 48,855
  output (45,317 thinking), 2,261,284 cache reads. Weekly remaining 95% to
  94%, five-hour remaining 81% to 75%.
- On `cbd9045d`, both new regressions failed on the previous code and
  passed with the fixes. The Mac mini passed both builds, the plist check,
  853 Core tests, the separate clipboard check and 142 Release keyboard
  tests. The runs excluded language fixtures under the test policy. One
  layout test and one optional keyboard test skipped. The installed,
  signed and notarized Mac build launched in test mode. The runner put
  back build 100 and the original preferences. A separate in-process
  `NSTextView` probe returned “One. + Two. mine” after out-of-order
  replacements and a manual edit. With simulated Spark offsets it wrote
  only “Sent.” and with identical words it confirmed “Same.” without
  another write. This exercised the coordinator and ledger, not external
  Accessibility. An offscreen signed probe also rendered the Mac pill.
- Third Neon pass on `cbd9045d`: 93/100, no open High or Medium. One Low:
  the insertion guard could see a field the app identified but fitting
  and read-back could not. Use the same identity check for all three,
  keeping app-only lookup off for drafts. Cost: 166,603 input, 44,550
  output (42,109 thinking), 703,344 cache reads. Weekly remaining 92% to
  91%, five-hour remaining 69% to 65%.
- Fourth Neon pass on `c172749e`: 96/100. The lookup finding closed.
  One Low: an opted-in Return still used only system focus. Pin and
  recheck the same control for Return, only for a confirmed final, never
  for a draft. Cost: 64,463 input, 24,799 output (23,398 thinking),
  152,714 cache reads. Weekly remaining 91% to 90%, five-hour remaining
  62% to 60%.

The release owner handles rollout. Roll back the PR as a unit if needed:
the bridge additions are optional and no stored History migration is required.
