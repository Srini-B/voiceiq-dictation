# Claude Sonnet 5.5 for release notes

Cyron chose Claude Sonnet 5.5 for release notes starting with 0.16.0.
The generator sends the same prompt and schema to Anthropic's Messages API.
GitHub confirmed the new Actions secret. The old OpenAI secret remains in
place for rollback. No other workflow references it. Local eval scripts
read an environment variable of the same name.

Offline checks covered platform lists, notices, empty results, the TestFlight
length limit, refusals and truncated replies. A personal Amp secret took
precedence over the project key and caused HTTP 401. We replaced the GitHub
Actions secret `ANTHROPIC_API_KEY` with the value of the dedicated Amp
project secret `RELEASE_NOTES_ANTHROPIC_API_KEY`.

The unpublished v0.14.0 to v0.15.0 run with that key produced all three
files. The Mac and iPhone files each matched the original notice, shared
bullets and their own section of the GitHub notes.

Neon scored #389 at `e8affc2e` 94/100 with three Low findings. Offline
checks reproduced all three and passed after the fixes. The generator now
trims key whitespace, rejects embedded newlines, reports HTTP status and
provider error type without headers or message text, and stops cleanly on
malformed or textless replies.

Review `voiceiq-c54f-389.json` used 40,064 tokens (26,423 input, 13,641
output including 11,189 thinking, 40,309 cache reads). Weekly quota went
from 84% to 83% and five-hour quota from 34% to 33%.

To roll back, revert the provider change before the next version bump.
