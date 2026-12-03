# 2026-12-04: The writer's connection opens during the dictation (#276)

## Why

On 3 Dec, a latency run measured main at p90 2.69 s from key-up to inserted text, in TextEdit with every option on. In all 24 runs, the writer call (GPT-6 Luna on the LLM Gateway) opened a new connection. Each one spent a median 491 ms on TCP + TLS from India before it sent anything. Every request has had its own ephemeral URLSession since 2026-10-02 (activities/2026-10-02-transport-per-request-sessions-mai-clean.md), because reused idle HTTP/3 connections had failed with QUIC resets.

## What else was checked

- **Realtime STT WebSocket:** it already opens at key-down, before the microphone starts, so its handshake runs while the person speaks. It is unchanged.
- **Other per-dictation HTTPS calls:** none are on the key-up path. Pre-recorded STT runs only when the stream fails, and meetings, key checks and the retry queue run outside a dictation.
- **The gateway** (`llm-gateway.assemblyai.com`, an AWS load balancer) sends no `Alt-Svc` header, so URLSession stays on HTTP/2 there. An idle connection still answered after 40, 58, 62, 90 and 130 s.

## Change

- `DictationCoordinator` calls `TranscriptionServicing.warmUpWriter()` when the capture starts (key-down) and at finalize (key-up).
- `AssemblyAIClient.warmUpWriter` keeps one ephemeral session per dictation and sends a GET to the chat completions URL with only a User-Agent. It has no key and no body, the gateway answers 405, and the request bypasses the cache. Nothing of the dictation leaves early and nothing counts against the account. The key-up call reuses the connection if it is still open, or reconnects while the transcript finishes.
- The writer's first attempt (`stage == .cleanup`) takes that session once, and only if it was warmed in the last 45 s. The hedged second attempt, the retry after a lost connection and every other request open their own sessions, as before.
- It is skipped without a key, and with On device dictation and writing Off.
- Per-attempt metrics moved from the session delegate to a task delegate, so `transport.jsonl` still records every attempt and shows `reusedConnection: true`.

## Measurement (Mac mini, 4 Dec 04:48–05:03 IST)

Both builds were signed and notarized 0.9.0 (95), installed as /Applications/VoiceiQ.app in test mode. The setup matched the 3 Dec run: TextEdit, writing rules, screen context, a 30-term synthetic Dictionary, field text, the same 10 `say` clips (9–10.5 s), window switches during each dictation, and blocks of A A B B. All runs used one test key with no other user, and there were 0 429s in the counted run.

| Key-up to done | A: main 44b79c57 | B: 3e0eecef |
|---|---|---|
| p50 | 2479 ms | 1908 ms |
| p90 | 2528 ms | 1947 ms |
| Writer total (median) | 1722 ms | 1169 ms |
| Writer connect (median) | 490 ms | reused, 10 of 10 |

The other stages were the same in A and B: finalize 71/72 ms, transcript 600/589 ms, insert 18 ms. An earlier attempt at the run was voided by a single writer 429 (cause unknown, the key's shared quota) and rerun after 10 minutes. 01ba93cc, which awaits the warm-up's answer and bypasses the cache, was tested with `swift test` (513 tests, exit 0) but not timed. The service calls the warm-up from its own task in both versions, so a dictation never waits for it.

## Residual

- A dictation held longer than 45 s reconnects at key-up. If that is shorter than the handshake, the writer still pays part of it.
- With two dictations in flight, either writer may take the warm session. Both send normally.
- If a dictation ends before the writer runs (cancel, silence, a failed stream), its warm session stays idle until the next dictation reuses it or replaces it. That is at most one session, because the client lives as long as the app.
- If the writer takes the warm session in the moment before the warm-up GET has started its task, the GET fails with -999 on the invalidated session and is ignored. The writer is unaffected.
- A 429 without a short `Retry-After` on the writer's first attempt still inserts the transcript tidied, with no retry. That is existing behaviour.
