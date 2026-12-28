# Keep the shipped mixed-call rule

The fourth 0.29.1 release review found two more cases where the new comparison lost a speaker that 0.29.0 kept. An undetectable change in noise could switch the decision, and half a second of solo speech could reverse the opening eight seconds. Restore the 0.29.0 mixed decision instead of adding another threshold. This retains its limitations with noisy echo. Keep DC centering, the hum and vowel checks, playback bounds, and the separate-track overlap rules. Use noise-aware mic activity when choosing a quiet playback sample after a mute.

Mixed-call retries now use v12. Both older providers' caches and the unreleased v11 mixed cache can contain incompatible labels and reference clips. Leave their files alone and keep room and split-track retries on their existing versions. A retry may incur another transcription charge. No change to consent or saved transcripts.

Run `swift test --package-path VoiceIQCore --filter MeetingTracksTests` on the Mac mini. The synthetic sweep compares individual windows to the shipped decision and checks the fourth review's opening words, mute and solo tail. Seeded provider caches exercise mixed and room retries without keys. A rollback to the previous revision would restore the experimental calculation and old cache selection, so keep the release on 0.29.0 if verification fails.
