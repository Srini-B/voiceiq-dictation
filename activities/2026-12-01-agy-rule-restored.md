# 2026-12-01: agy and Neon reviews allowed again, with limits

## Why

On 2026-11-29 cyron banned agy (Google Antigravity CLI) and Gemini 4 Neon through it. Section 6 of the Antigravity Additional Terms then called "using the Service in connection with products not provided by us" and "using third party software, tools, or services to access the Service" a breach that "may be grounds for suspension or termination of your Antigravity and/or Gemini CLI accounts". An agent driving agy on BlueLobster fell under that.

Google rewrote §6 around 2026-11-30 to 2026-12-01 (the Wayback snapshot of 2026-11-28 still has the old text). It now says:

> "running the unmodified Antigravity harness through its supported interfaces—such as wrapping it with a third-party UI (e.g., via agent client protocol), calling it as a tool or subagent from another harness, using the Antigravity CLI in headless mode, or configuring it through supported customization and extension mechanisms (such as custom agents, MCP servers, skills, rules, hooks, plugins, or supported prompt extensions)—is permitted."

It still forbids using Antigravity credentials outside the official runtime, "repurposing the Antigravity harness to act as a raw model proxy for an external agent loop or inference backend", and "sharing, pooling, or reselling individual entitlements across multiple users". A breach now means "suspension of your Antigravity access with an appeal path", with "no impact on your broader Google account".

cyron approved bringing agy back on 2026-12-01, unmodified, on the Linux BlueLobster runner.

## Change

AGENTS.md replaces the ban with a rule that allows Neon reviews through agy alongside Fable 5.2, with these limits: official unmodified agy on BlueLobster only; cyron's account only, with its login kept inside agy; review tasks only, never one call per item to score; no real dictation or meeting text; Enable Telemetry off (checked with `/config` in agy); stay within quota. The weekly-limit fallback stays: if Neon's reset is more than a day away, Fable 5.2 alone is the gate.

## Open

- On 2026-12-01 the FAQ (antigravity.google/docs/faq) still said "Wrapping `agy` inside third-party coding agents or applications … is not supported under consumer plans", and Google forum staff said the same up to 2026-11-23. The FAQ is not part of the Agreement (§1 lists the Google Terms, the Antigravity terms and the Privacy Policy), but enforcement may lag the terms. If agy access is suspended, stop and tell cyron; don't appeal or switch accounts on his behalf.
- The Google Terms forbid "using AI-generated content from our services to develop machine learning models or related AI technology". Neon reviews of code are fine; don't feed Neon's scores into prompt tuning without asking cyron.
