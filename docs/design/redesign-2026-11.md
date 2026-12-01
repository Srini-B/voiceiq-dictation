# VoiceiQ design system (November 2026 redesign)

VoiceiQ is one calm app on the Mac and the iPhone. Every page is a white
canvas with ink type and hairline lists. The brand blue marks actions, and
red appears only while something records. This file is the contract for the
shared tokens in `VoiceIQCore/Sources/DesignSystem/VQ.swift`. The iPhone's
`Theme` and the Mac's `VoiceIQUI` read their values from those tokens.

It replaces the colour and type sections of `experience.md`. The motion
tokens (`VoiceIQMotion`) and the sound design in that file still apply.

## Direction

- **Layout and restraint.** These follow Voicenotes, on iPhone and on the web,
  and its Mac app for the Mac:
  - one large page title (on the Mac, and on iPhone pages other than Home and
    Notes), a capsule search, and plain hairline lists grouped by
    day, with no cards;
  - a document-style detail page;
  - one dark action pill;
  - grouped cards only in Settings.
- **Gaps in that reference.** Other apps fill in only where Voicenotes has no
  matching screen:
  - Superwhisper, for the menu bar menu;
  - Wispr Flow, for the Dictionary page;
  - Granola and Superwhisper, for the Mac permission checklist.
- **VoiceiQ's own identity:**
  - Google Sans Flex, with light weights (300–350) for large titles;
  - the brand blue as the only accent;
  - the Talk key, a blue rounded square with the talk mark (a short waveform
    in front of the VoiceiQ face, as on the keyboard's Dictate button) that
    turns red while recording;
  - its own wording: "Written / What you said" and "Search what you said".

## Colour

| Token | Light | Dark | Use |
|---|---|---|---|
| canvas | #FFFFFF | #0F1012 | Page background |
| grouped | #F5F6F8 | #0F1012 | Settings pages, the Mac sidebar |
| surface | #FFFFFF | #1A1B1E | Cards on grouped pages, menus, sheets |
| fill | #EFF1F4 | #222428 | Search, switch tracks, selected row, chips |
| hairline | #E7E9ED | #2A2C31 | Rules between rows, rings |
| ink | #121419 | #F2F3F5 | Titles and body |
| ink2 | #3D414B | #C9CBD2 | Icons, secondary text that must read |
| muted | #686C76 | #8E929C | Meta, previews, captions (4.5:1 or more on white, grouped, cards and fill) |
| faint | #A2A6AF | #5D6169 | Placeholders and words still arriving only |
| accent | #2252BC | #7098F5 | Buttons, links, selection, the Talk key |
| accentSoft | #E8EEFB | #1B2540 | Wash behind a selected chip |
| accentFill | #2252BC | same | A prominent button's fill under white text (white on the dark accent reads 2.8:1) |
| onAccent | #FFFFFF | #0B1430 | Text on accent |
| record | #E5484D | #FF5F5F | Recording only |
| recordSoft | #FDE8E8 | #3A1A1B | Halo around the recording key |
| recordFill | #C4343A | same | Stop buttons and the recording Talk key, under white (white on record reads under 3:1 in dark) |
| recordText | #B3282E | #FF5F5F | Red text or tint on a pale wash, such as a muted mic |
| success | #1C8C52 | #4CC38A | Allowed, saved |
| warning | #B25E09 | #F0A44B | Needs attention |
| pill / onPill | #121419 / #F2F3F5 | same | The floating Mac pill, dark in both appearances |

On the Mac, secondary text uses `muted`, not the system `.secondary` grey
(#808080 on white, 3.9:1): row meta, form footers (the shared Speech and
Granola sections too), captions and chips. `muted` reads 5.3:1 on white, 4.9:1
on `grouped`, 4.6:1 on a Settings card and 4.7:1 on `fill`. On a selected row,
meta and chips switch to the system primary, so they turn white on the
selection fill. Prominent buttons with white labels ("Save", "Update notes",
the Granola "Import") fill `accentFill` (#2252BC; `primaryFill` on the Mac points at it;
white reads 7:1), since white on the dark accent (#7098F5) reads
2.8:1. The speaker card's "Another line" uses `ink2`, because the card is
tinted with the speaker's colour; Record keeps `accent` under `onAccent` (6.5:1 in
dark); in an inactive window, where macOS swaps the tint for a grey bezel, its
label is `ink`. Every pill surface (capsule, tinted chip, success badge, and the
macOS 14–15 fallbacks) has a 1-point white rim at 22% so its edge shows over a
dark window.

The Mac app's AccentColor asset, which AppKit uses for controls the app does
not draw (alert default buttons, switches, checkboxes, focus rings), is
#2252BC in light and #3A6FD8 in dark: white reads 4.7:1 on the dark value,
where `accent` #7098F5 read 2.8:1, and the fill still reads 3.5:1 against a
dark window. Links, Markdown links and borderless text buttons set `accent`
as their tint (Links also as their text colour), so they keep 6:1 on dark
pages. macOS uses the asset only while the user's accent setting is
Multicolor.

## Type (Google Sans Flex)

| Style | iPhone | Mac | Use |
|---|---|---|---|
| display | 32 / 300 | 26 / 350 | Page titles |
| title | 26 / 300 | 22 / 350 | Dictation and meeting titles |
| title2 | 20 / 400 | 17 / 450 | Section titles inside a page |
| headline | 16 / 560 | 13.5 / 600 | Row titles, button labels |
| body | 16 / 400 | 14.5 / 400 | Dictation text, transcripts (1.5 line height) |
| callout | 15 / 400 | 13 / 400 | Settings rows, explanations |
| meta | 13 / 400 | 12 / 400 | Time, app, duration |
| caption | 12 / 500 | 11 / 500 | Day headings, group labels |

Sizes are size / variable weight. iPhone sizes scale with Dynamic Type.
Numbers use tabular figures.

On the iPhone, Home and Notes keep their title inline (17 / 560, centred) on
an opaque canvas bar: their search fields are always shown, and on iOS 26 an
opaque bar drops the large title. Rows never show behind the bar. `display`
is for the other large-title pages.

## Spacing, radius, elevation

- **Spacing** is on a 4-point grid: 4, 8, 12, 16, 20, 24, 32 and 48. The page
  margin is 16 on the iPhone, the system layout margin that large titles and
  inset lists use, and 24 on the Mac.
- **Radius:**
  - Chips, search, switches and buttons are capsules.
  - Cards are 16. Sheets are 28. The iPhone's Settings lists keep the system
    inset-grouped radius, so they scroll, swipe and select like Settings. The
    Mac Settings forms also keep the system grouped form, with its card
    colours and radius, so their controls behave like System Settings.
  - Mac list selection is 10.
  - The Talk key is 20 on a 60-point square.
- **Elevation.** Pages are flat. Only floating things cast a shadow: the dock
  and its Talk key, the player, banners, menus and the pill. They share one shadow, `VQ.Shadow`
  (black at 10%, radius 14, 6 down; `vqFloatingShadow()`). The dark Mac pill
  keeps its own deeper shadow so it reads over any app. Cards use a 1-point
  hairline ring instead.
- **Icons** are outline SF Symbols in `ink2`. Coloured icon tiles are not used.

## Components

| Component | Description |
|---|---|
| Page title | Display style, with an optional one-line muted summary below it. |
| Search capsule | Fill, with a magnifier and muted placeholder text. On the Mac, focus draws a 2-point `accent` ring (6.2:1 on fill in light, 5.6:1 in dark), since the plain field gets no system ring. |
| Note row | Meta, then a title (headline, two lines), then a muted two-line preview. Below that sits a duration chip. A hairline runs below the row. |
| Row actions | One pattern per platform (cyron, 2026-11-29). iPhone and iPad: every action on a list row is a swipe, leading for the row's own actions (Prioritize, Copy, Rename, Folders) and trailing for Delete; no ⋯ on rows and no long-press menus. Mac: an always-visible ⋯ at the row's trailing edge (`RowMoreMenu`, `.rowActions`) holds every action, and right-click shows the same menu; no ✕ on rows. |
| Day header | Caption style in muted text. |
| Duration chip | A capsule with a hairline ring. |
| Circle button | A 38-point circle on the iPhone, 30 points on the Mac. It has a hairline ring and one symbol. |
| Action pill | Ink for the main action (Copy, Share), accent for a setup step, fill for a secondary action. |
| Segment switch | Two to four options in a fill capsule (with a hairline ring on iPhone, where it sits on grouped pages). The selected option sits on canvas with a hairline ring. Drawn from the tokens on both platforms, not a system segmented control, whose track the system tints. |
| Grouped card | Settings only. Each row has an icon, a label, a muted value, and a chevron or a toggle. |
| Talk key | See [Direction](#direction). |
| Player capsule | Floats while audio plays. |
| Permission row | An icon, a title named for the benefit, and the reason it is needed. On the right is Allow, then Waiting…, then ✓ Allowed. |
| Key cap | A small fill rectangle for a shortcut. |
| Empty state | One line of muted text, with no illustration. |

## Mac first-run permissions

The Mac setup asks for every permission on one screen, a checklist card
(surface, radius 16, hairline ring, hairline rules between rows). It replaces
the separate microphone and Accessibility screens.

| Row | Required | Why VoiceiQ needs it |
|---|---|---|
| Microphone | Yes | Hears you while you dictate. |
| Accessibility (the list's name on newer macOS) | Yes | Watches for the dictation key and types where the cursor is. |
| Screen Recording | No | Reads names and words on screen so they are spelled right. |

- **Row.** A 34-point fill tile with an outline symbol in ink, the
  permission's name (headline), and a one-line benefit in muted.
- **States, on the right.** Allow (an accent capsule; a fill capsule for an
  optional row), then a small spinner with Waiting… once asked, then
  ✓ Allowed in success. Clicking Waiting… opens the pane again.
- **Detection.** Every grant is read twice a second while the screen is up
  and again whenever VoiceiQ comes to the front, so rows turn green without
  a click. After 10 seconds of waiting, or when macOS applies a grant only
  after a restart, a line offers Restart VoiceiQ.
- **Guide.** Opening a System Settings pane also shows a small floating card
  at the right edge of the screen that never takes focus. It says what to
  do there ("Turn on VoiceiQ" for the microphone, "Drag VoiceiQ into the
  list, then turn it on" for the others), and its app icon can be dragged
  into the list. It closes once that permission is granted.
- **Microphone check.** Once the microphone is allowed, a line under its row
  says whether sound is arriving and offers the input picker.
- **Footer.** "The first two are required" in muted, then
  Continue, which stays disabled until both are granted.
- **Not asked.** Input Monitoring. The key is read through active event
  taps, which macOS grants under Accessibility.
