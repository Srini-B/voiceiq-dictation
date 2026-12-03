# Dictionary: several heard-as forms per word, and editing (2026-12-03)

cyron could not add a second "heard as" to a word: `DictionaryStore.add` refused any word already in the Dictionary. He also asked to edit entries. Now a word holds any number of heard-as forms, an add is refused only when the exact word and heard-as pair is there already (case-insensitively), and every entry can be edited.

## Data shape

One `DictionaryEntry` per word, as before. Its single optional fields became lists:

- `misspellings: [String]`: heard-as forms the user typed. Each is a wrong→right rule (`replacementRules()`, `spellings()`, the on-device aliases), as `misspelling` was.
- `learnedFrom: [String]`: transcript wordings learned from fixes. Still informational only, never a rule.
- `heardAs` is both lists, typed first; `hears(_:)` checks one form against them.

Stored JSON keeps `misspelling` and `learnedFrom` as single strings (the first of each list) next to the new `misspellings` and `learnedFromList` arrays, so builds from before this change still read every entry and their sync still keeps one entry per word. An entry without the arrays (saved before, or rewritten since by an older build, which drops them) reads as its single strings, and an old auto-learned `misspelling` still becomes a learned form. An older build that rewrites an entry keeps only its first form of each kind.

Why two lists rather than one: a typed form is a rule that rewrites every later occurrence, a learned form is not (#226 showed learned pairs flip real names). Keeping the kind per form lets an auto-learned word take a typed form, and a word the user added take a learned one, without either becoming the other. Editing keeps the entry's `source`; a form the entry had learned and still has stays learned, any other is typed. Typing (in the add row) a form the word had only learned makes it typed.

## Behaviour

- **Add** (Mac add row, iPhone Add, CSV import, keyboard): a new word, or new heard forms for the word there. Refused only when nothing is new. The add row says "X is now also heard as …" or "X is already heard as …".
- **Edit** (Mac ⋯ menu and right-click › Edit…, inline in the row; iPhone and iPad leading swipe › Edit, a sheet): the word, each heard form (remove one, add another), and Prioritize. `DictionaryStore.edit` refuses an edit that repeats a pair another entry for the same word has (with no heard forms: when that word exists at all), and otherwise folds the edit into that entry, as adding the pairs would. Same id, so sync treats it as an edit.
- **Sync**: `DictionarySnapshot.merge` still keeps one entry per word; when two devices added the same word, the older entry survives heard every way either was.
- **Learning** (Mac `EditLearner`, iPhone keyboard fixes through `DictionaryStore.learn`): a fix to a word the Dictionary has, heard a new way, adds that wording to the word's learned forms instead of being skipped. The same pair again is skipped. A just-learned word edited into a word the Dictionary has now folds its wording into that word. `EditLearner` now counts "just learned" (`reEditSeconds`) from `createdAt`, not `updatedAt`, so undoing a fix that gave an older word one more form, or a user edit to it, cannot delete the word.
- **Same change time, different copies** (Neon review): an older build rewrites every entry it saves with only the first form of each kind and the same `updatedAt`, and a device that folded another device's copy of a word keeps the survivor's `updatedAt`. `merge` used to pick one such copy by its JSON, which could drop forms everywhere. It now keeps every form either copy has (`DictionaryEntry.take`); removing a form is an edit with a later time, so it still wins. The JSON tie-break sorts keys.
- **CSV**: export writes one row per typed pair; import reads them back as pairs.
- **Writer**: unchanged. It still gets `spellings()` (now the first 10 typed pairs, so one word can contribute several) and `replacementRules()` (every typed pair). Learned forms still reach no prompt; #232 owns whether they should.

## Test

`DictionaryImportTests` (VoiceIQCoreTests): several forms per word, exact pair refused case-insensitively, rules and spellings carry each pair, CSV round trip; entries in the old shape read and write both shapes; edit keeps id and source, keeps learned forms learned, refuses a repeated pair, folds onto an existing word; sync joins one word's forms from two devices. `EditLearnerTests` (macOS): a second wording of a learned word is learned, the same pair again is not; undoing a fix that added a form to an older word keeps the word.
