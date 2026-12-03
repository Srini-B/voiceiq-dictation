# Speaker naming: no name for whoever answers an absent invitee

**When:** 2026-12-03.

**Why:**
- A check of a proposed rule turned up a live wrong-name bug in `ScreenSpeakerNames.byAddress`. The proposed rule named the only far-side voice from the owner's "Daniel, …" with no calendar (PR #253). It was dropped after it named Grace "Rahul".
- The check ran `byAddress` over the eval scripts with the owner and one other person alone. With the calendar passed, the existing code made the same mistake: in s3-four-people with Rahul away, the owner's "Rahul, how did the onboarding email test go?" is answered by Grace, and she was named Rahul Mehta.

**What changed:**
- An address names the voice that answers only when the call window shows the name addressed (a one-word tile only for the one person it can be).
  - The first version also accepted "every invitee has a voice". Neon's first review tightened it: the owner on their own track, no voice named as a guest, and the window's count agreeing.
  - CodeRabbit then showed that no count rules out a guest taking an absent invitee's place, so that path is gone.
- Every name a voice answered, set-aside replies included, counts against it (Codex on #255). A voice is named only when everything it answered is the one name it got a vote for. A name another voice also answered is nobody's. Addresses to people already named don't count, so a voice cutting in after one keeps its own name.
- An answer with he, she, him, her, his or hers names nobody, since it talks about someone else ("He's on mute").
- New test: `testAThirdPersonAnsweringAnAbsentInviteeIsNotNamed`.
- `testTheEvalMeetingsNameNoVoiceWrongly` reads every eval/meetings script with its true speakers and a call window showing the people there, with and without the calendar. It covers the whole meeting and the owner alone with each other person, and fails on any wrong name. Without a window it expects no names at all.
- Existing tests that relied on one voice answering with two people invited now pass a call window showing the person, so each still reaches its own guard. These include the interjection, merged-voice and already-named tests (Neon's second review), and the Sara / Sara Smith test (Neon's third review). The covering-for-Sara replies no longer say "she" or "her", so they still reach the self-introduction guard (Neon's first review).
- A full-name tile vouches for its person even when a one-word invitee ("Sara") shares a word with it (Neon's third review).
- The eval-scripts test also checks that all four scripts were read, and that the whole meetings keep their names: Nihal and Muhammed Hafeed in s2, Sara Lindqvist and Rahul Mehta in s3, Dana Whitfield in s4.

- Follow-up after the merge (Neon's fourth review, Low): the user's own answer to an address also counts in `answered`, so another voice answering the same name later is not named by it.

**Cost:** no address naming without names in the call window: Slack huddles, phone calls, and windows that never show a name. In the eval scripts with a window, the whole meetings keep their names. Names still come from the window itself, the notes request's own reading and `byElimination`.

**Rollback:** revert the PR. Nothing is stored differently.
