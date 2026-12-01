# 2026-12-01 — Mac draft skipped per place, not per app

**What:** A Mac draft swap that fails for the field's own reason now skips the draft only in that place (`DraftPlaces`): browser + page host + field kind in a browser, app + field kind elsewhere. Before, the whole app lost drafts until VoiceiQ restarted, so one Gmail miss stopped drafts in every Chrome site. Learned places persist in `draftSkippedPlaces` (local, not synced) and are retried after 30 days. Google Docs, Slack and Monaco in Safari are skipped from the start. In a skipped place the written text goes in once, with no "Kept as heard" note.

**Why:** cyron asked for skipping where the swap can't work, learned per site rather than per browser (Space thread T-01a1cd83).

**Survey (Mac mini, 0.8.0 (94), 55 dictations, each after a relaunch; thread T-01a23277):**
- Swapped every time: Chrome and Safari input, textarea, Lexical; Chrome contenteditable, plaintext-only, Monaco; TextEdit; Messages; VS Code search box.
- Failed only on an empty field (empty rich editors read as "\n"): Quill, Tiptap, CodeMirror 6 (Chrome and Safari), ChatGPT, VS Code editor, Gmail. 94 lacks #223, whose empty-line rule on main covers this.
- Failed after "Hi Priya," (space read back as U+00A0): Safari contenteditable and plaintext-only, Gmail. Also fixed by #223 on main.
- Fails on main too, so skipped up front: Google Docs (paste shows in the doc, never in the field), Slack web (' becomes ’, read as an edit), Safari Monaco (both texts end up in the field).
- Page address: the web area's AXURL or the window's AXDocument in Chrome; AXURL only in Safari (no AXDocument); Google Docs' nearest web area is an `about:blank` iframe, so the outermost one counts. `BrowserPageURL` already reads it this way, through Accessibility only: no Automation prompt. Electron apps (VS Code) report one fixed `vscode-file://` URL, so they are keyed by app and field kind.
- Not covered: Claude.ai, Notion, X, LinkedIn, WhatsApp Web (need logins); Firefox, Arc, Edge, Brave and Electron desktop apps other than VS Code (not installed); Notes (would sync).

**Verified (Mac mini, signed unpublished build from 5f2cf7af, thread T-01a23277):** swift test 425 tests, 0 failures at cd7e0db7. Chrome Quill, Tiptap, CodeMirror 6, Gmail (empty and "Hi Priya,"), ChatGPT and the VS Code editor now swap. Google Docs, Slack web and Safari Monaco take one paste of the written text and no draft. `draftSkippedPlaces` stayed empty throughout. Two false pills found and fixed in the next commit: Safari contenteditable after "Hi Priya," landed but said "Couldn't see the text land" (Safari reads back an extra line break), and Google Docs with text said "The text didn't go in — copied" after a paste that landed.

**Reviews (PR #244):** Neon (agy) and CodeRabbit found a cancel/focus loss that could learn a 30-day skip, an embedded "://" read as the host, no selection restore after a whitespace-tolerant swap, and Return after an unchecked Docs paste (fixed in db3ad93c). Fable 5.2 scored db3ad93c 84: misread counts reset by every landed swap (so Gmail-after-Return never got skipped) and the place logged in clear to the debug log; also hosts saved in plain text, browser channels keyed as apps, typing during the landing counted as a misread, and unreadable pages never learning. All fixed in the next commit; misreads now count per run, places are saved hashed.

**Left open:** Gmail "Hi Priya," then Return still misreads (caret reported before the line break); it now costs two dictations in Gmail's compose body per run, not drafts in all of Chrome. The review commits after f5bd70e8 are checked by unit tests only; the swap and paste behavior they touch was verified on the signed f5bd70e8 build.
