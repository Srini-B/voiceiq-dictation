# 2026-11-29: Line-break decision, review follow-up

Fixes from a Claude Fable 5.2 review of the line-break decision
(`activities/2026-11-29-line-break-decision.md`, pull request #215).

## Web chats were never recognised (High)

`FieldKind.inApp` took the page's host with `URL(string:)`. The Mac hands it
the page as `BrowserPageURL.displayForm` makes it: host and path with no
scheme, such as `app.slack.com/client/T0`. A string like that has no host
to `URL`, so no entry of `chatPages` ever matched. Every chat composer in a
browser (Slack, Discord, WhatsApp Web, ChatGPT, Claude) counted as a
document, where a greeting or a finished line may be followed by a blank
line the writing model asked for.

`inApp` now adds `https://` to a page without a scheme, as
`BrowserPageURL.displayForm(ofAddressBar:)` does for the address bar's text.

The line-break eval did not catch this: each case states its field kind, so
the eval never ran `inApp`. `DeliveryRouteTests.testAChatPageInABrowserIsAChat`
now does, with the page in the form the app passes.

## Copy in the Live Activity kept the line breaks (Low)

`AppModel.copyWaitingResult` put the waiting result on the clipboard with
the line breaks that ask for a start. A paste cannot read the field, so the
copy now drops them (`LineStart.dropped`), as `copyIfNotTyped` already did.

## Checks

- Linux Swift, the test's four assertions against the package's
  `VoiceIQBridge` sources: before the fix the scheme-less Slack page read
  as a document; after it, all four hold.
- CI: package tests, Mac build, iPhone build.

Not checked: a signed build in a browser on a Mac.
