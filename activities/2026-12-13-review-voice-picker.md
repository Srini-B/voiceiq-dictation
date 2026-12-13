# 2026-12-13: Keep the active speaker picker open

The deferred Neon review of #375 found two cases where Review voices
lost a selection. Both speaker lists now let a dismissal close only its
own row. Review voices trims a typed name before deciding whether it
overrides a suggestion or qualifies for Reset. Saved labels stay intact.

On `b6069077`, [the regression test](https://github.com/Srini-B/voiceiq-dictation/actions/runs/49051029152/job/150879890667)
found no Alex, listed both speakers as unnamed instead of just the second,
and treated whitespace as a typed name.
