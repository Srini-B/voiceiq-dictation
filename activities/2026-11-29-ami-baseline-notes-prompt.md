# 2026-11-29: AMI baseline on role names, and three notes-prompt rules

## Why

#165's M5 gate scored AMI 89.7 on its first three runs (91, 89, 89) against a 90.0 floor, 90.3 over six, and #172 changed how the eval names AMI speakers. No stored baseline used the new names, so the floor gated nothing. The release owner asked for a fresh baseline, then for a notes-prompt fix for 0.8.1, because AMI M5 at 90.3 sits too close to its floor.

## Baseline (origin/main 91c563e2, 0.8.0)

AMI ES2004a, prepared again with `prepare.py --ami ES2004a --no-synthetic`. The owner is "Project Manager", and the reference names speakers by role. There were 3 runs, each with fresh AssemblyAI transcription, on the Mac mini. Notes came from gpt-6-luna through AssemblyAI's LLM Gateway; no Gemini was used. M5 was judged in the Fable judge thread (T-01a216f5, set up as Claude Fable 5.2) on the #165 gate's standard.

| Run | M1 | M2 | M3 | M4 | WER (mic / far) | M5 |
|---|---|---|---|---|---|---|
| 1 | 90.0 | 85.4 | 81.9 | 80.4 | 14.7 (6.1 / 20.6) | 90 |
| 2 | 90.0 | 85.3 | 81.8 | 80.3 | 14.8 (5.9 / 20.9) | 91 |
| 3 | 90.0 | 85.3 | 81.9 | 80.4 | 14.8 (5.7 / 20.9) | 90 |
| Mean | 90.0 | 85.3 | 81.9 | 80.4 | 14.8 | **90.3** |

- M1–M4 match the 0.7.19 3-run mean (90.0 / 85.3 / 81.9 / 80.3). Role names moved no transcript score.
- "Project Manager" appears only on the owner's mic track (about 378 s, 80% overlap with the reference PM). The far-side voices stay "Speaker N", because AMI has no screen names or calendar. A 20 s far-side cluster, mostly PM audio, is the speaker matched to nobody; it partly echoes "Hello everybody. Hi. I'm Sarah." (an M2/M3 fault, not M5).
- What #172 fixed: "the note owner" appears in 0 of 3 runs (2 of 6 on #165), and no raw "Speaker N" reaches the notes. Runs 2 and 3 call the PM "Sarah", correctly; she says "I'm Sarah, the project manager" at 01:20.
- What still cost points:
  - a vague group action in 2 of 3 runs ("Complete individual work on the remote control project");
  - price, cost and profit target filed under "Risks" in 3 of 3;
  - one misattribution: run 3 credits Sarah with Speaker 4's LCD-cost question, which Sarah only answered with "Yeah".

## Change

Three rules in `MeetingNotesPrompt.rules`, plus the planning type's "Risks" description in `MeetingKind`:

1. A step the whole group took on ("we'll all…", "each of us") is one action owned by the output language's word for "Everyone". It used to have owner null. A "we" meaning the team, a step one person then takes, and a step split by name are not group steps. The text says the work and what it is for only when the transcript does. The app renders the owner as "Everyone: …", and in Markdown as "(Everyone · in half an hour)".
2. A risk is only something that might go wrong. A price, cost, budget or target that was only stated sits with its goal or scope, or in notes; a doubt or problem someone stated about it stays a risk.
3. A question or concern is credited only to the person whose own line raises it.

The review of the first draft (Fable, High) found its examples were ES2004a's own reference action and Problem line, so the AMI gate would have rewarded copying. The examples now come from other domains, and the gate adds a meeting the prompt never saw.

## Gate and result

Ship only if AMI M5 goes up and neither synthetic set (s3 94.0, s3-echo 94.3 from #165) drops more than 0.5. Each set gets 3 notes-only runs on the same transcripts as its baseline. Two checks added after review: s4 (whose "we sign for one year. Dana, you'll run the negotiation?" must not become an "Everyone" action), and AMI ES2004b, unseen, with notes from main and from this branch on one transcript. Same judge, no Gemini.

## Result

Judge: the Fable thread (T-01a216f5). No Gemini. All runs are notes-only on the baseline transcripts, except one fresh ES2004b transcription.

| Head | Set | Runs | Mean | Bar | Result |
|---|---|---|---|---|---|
| 7cc59253 | AMI ES2004a | 90, 89, 89 | 89.3 | above 90.3 | fail: the group step was dropped |
| 7cc59253 | s3 / s3-echo | 94.0 / 93.3 | | 93.5 / 93.8 | s3-echo fail: "then" deadlines |
| 7cc59253 | ES2004b, main / branch | 89.7 / 90.0 | | no harm | same |
| 806c0277 | s3 | 94, 94, 94 | 94.0 | 93.5 | pass |
| 806c0277 | s3-echo | 94, 95, 94 | 94.3 | 93.8 | pass |
| 806c0277 | s4 | 94, 94, 93 | 93.7 | no "Everyone", Dana owns the call | pass |
| dba73a2d | AMI ES2004a | 91, 90, 91 | **90.7** | above 90.3 | pass |

How the AMI notes changed:

- At 7cc59253 and 806c0277, the first draft had no action in every AMI run. The prompt says a group step is an action, but the model still left out ES2004a's loosely said "we're all gonna go off and do our individual things".
- The no-action retry quoted only "I'll" lines, which in this meeting are icebreaker chatter, so it came back empty in 2 of 3 runs.
- dba73a2d makes the retry also quote group lines ("we're all", "we'll each", "each of us", and "everyone will" from CodeRabbit). The action is then present in 3 of 3 runs, owned by Everyone. It names the work from the meeting's own 02:22 line, not from a prompt example.
- In 2 of 3 runs the first draft still drops the step, so the retry recovers it with a second notes call. Making the first draft keep it is a later prompt change.
- The other two rules hold. No price or target sits under Risks unless someone doubted it (was 3 of 3). No line is credited to the wrong person.
- The margin, 0.4 on three runs, is inside run-to-run spread: "no longer worse, probably a little better".

One thing that is not M5: from 7cc59253 on, most branch AMI runs name far-side Speaker 2 "Sarah". That cluster carries an echo of the Project Manager saying "Hi. I'm Sarah.", and the speaker-name rule names a voice that introduces itself. In the eval the owner is labelled "Project Manager", so nothing stops a second "Sarah". In the app the owner's own name holds it ("never give one name to two labels"). M1–M4 were identical to each run's own baseline (round 3, compare.py).

Code review: Fable approved at 2672f425. The first draft had 1 High and 3 Medium findings, all fixed; later rounds found only Lows, all fixed or noted. CodeRabbit's one finding was fixed.
