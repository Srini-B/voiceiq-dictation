# Claude Sonnet 5.5 for release notes

Cyron chose Claude Sonnet 5.5 for release notes starting with 0.16.0.
The generator sends the same prompt and schema to Anthropic's Messages API.
GitHub confirmed the new Actions secret. The old OpenAI secret remains in
place for rollback. No other workflow references it. Local eval scripts
read an environment variable of the same name.

Offline checks covered platform lists, notices, empty results, the TestFlight
length limit, refusals and truncated replies. Anthropic rejected the first
key with HTTP 401 during the unpublished v0.14.0 to v0.15.0 run. Hold the
release until the generator succeeds with a valid key.

To roll back, revert the provider change before the next version bump.
