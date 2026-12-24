# CSV import presets (first preset: Buckwheat)

Status: built. The preset and category review shipped in 5.4.4+432; the account picker is 5.4.4+433. Unit-tested, including saving to an in-memory database. The review sheet has not been run on a phone.

## Intent
The user is moving from Buckwheat to Pecan and wants their past spending in the app. A "preset" teaches the existing CSV importer one app's export format, so the user picks it instead of mapping columns by hand. This is a one-time migration, so the user's file is the test case.

## Goals
- Pick "Buckwheat" in the CSV import and get correct transactions: right amounts, signs, dates with time of day, categories.
- Never silently create categories or accounts: show a review step first.
- Make adding a second preset a data change (one map), not new import code.

## Non-goals
- No AI, no Excel or PDF reading (considered and deferred: more privacy exposure, needs the first AI write tool, overkill for a one-time move; revisit for unknown formats later).
- No duplicate detection across imports (the user imports once; re-importing doubles rows, and the confirm step says how many rows will be added).
- No change to how other CSVs import.

## Anti-goals
- Every Buckwheat row importing as income. The current importer treats `amount > 0` as income.
- Rows landing in a wrong or surprise category with no way to see it before it is saved.

## What the Buckwheat export looks like (user's sample)
`amount,comment,commit_time`; amounts positive with optional decimals (`476.28`); `commit_time` like `"12/1/26, 11:21 AM"` (month/day/two-digit year, 12-hour clock with AM/PM); no account, type or category column. `comment` holds one word per row from a small set (Lunch, Snacks, Utility, Meds, Dinner, Breakfast, Clothes, Movie), so it is the category.

## Approaches considered
1. **Presets on the existing importer** (chosen, the user said "you decide"). Deterministic, offline, private, testable on the real file.
2. AI import: flexible but sends statements to the model server, nondeterministic, needs a write tool and confirmation design. Deferred.
3. Presets now, AI later for unknown formats: compatible with 1; not built now.

## Design
1. A preset is a small map: file header names to fields (`amount`, `category`, `date`), a date format, and a sign rule (`allAreExpenses`: amount is stored negative).
2. Buckwheat preset: `amount` to amount, `comment` to category, `commit_time` to date with format `M/d/yy, h:mm a`, sign rule all expenses. Title stays empty (the category already says it); note stays empty.
3. On import, choosing a preset (or auto-detecting it when the header row is exactly `amount,comment,commit_time`) fills the column assignment, so the user skips the "assign columns" sheet.
4. Review step before saving: list each distinct category name in the file, with row count, defaulting to an existing Pecan category with the same name (case-insensitive), else "create new". Options per name: map to existing, create new, skip rows. One account picker for the whole file, defaulting to the current account. A row with an empty comment is listed under "Other". Skipping every category imports nothing.
5. The existing batching and `MethodAdded.csv` tagging are reused; nothing else in the importer changes.

## Constraints
- Follows `pecan-ui-primitives` (sheet and popup helpers), `pecan-localization` (new strings as `.tr()` keys in the generated translation JSON, not the CSV), `pecan-naming`, `pecan-project-layout`.
- Flutter 3.27.4 only. Every shipped commit bumps `+N` in `pubspec.yaml`.
- Tests run through the gg lock, one at a time.

## Left to the builder
Where the preset map lives (a const in or beside `importCSV.dart`), exact review-sheet layout, wording of strings, and a unit test that parses the user's sample rows (amounts negative, dates with time, 8 distinct categories).

## My calls (check these)
- `comment` becomes the category, not the title.
- All rows are expenses. If Buckwheat also has income rows in your full export, tell me how they look.
- Time of day is kept.
- No duplicate detection.
