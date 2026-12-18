---
name: pecan-localization
description: "Describes how Pecan localizes user-visible text (kebab-case .tr() keys, generated translation JSON, why the CSV source is stale after the rebrand). Use when adding, changing or renaming any user-facing string or translation key in the Flutter app."
---

# Pecan localization

- **Every user-facing string is a lowercase kebab-case key with `.tr()`:** `"delete-currency-question".tr()` (1,678 of about 1,712 literal calls). Question-style keys end in `-question`.
- **Placeholders use `namedArgs`:** `"key".tr(namedArgs: {"app": globalAppName})` (`widgets/ratingPopup.dart:61`).
- **Keys live in `budget/assets/translations/generated/<lang>.json`**, set up once by `InitializeLocalizations`. English is `en.json`.
- **The generator is stale for this fork.** `budget/assets/translations/generate-translations.py` rebuilds the JSON from `translations.csv` (downloaded from a Google Sheet), but the Pecan rebrand edited `generated/*.json` directly. Re-running the script or `scripts/update_translations.bat` would undo the rebrand strings.
- **Edit the generated JSON directly** for new or changed keys, in every language file you care about (at minimum `en.json`).
- **Do not add sentence-style keys** (`"Large Transaction Entry".tr()`). They only exist in `pages/debugPage.dart:141-153`.
- **Dynamic keys** (`item.tr()`) exist for enum-like lists such as `pages/addCategoryPage.dart:322`. Keep their keys in the JSON.
- **Combine translated text with runtime values** as `"${"key".tr()}\n$e"` (`widgets/accountAndBackup.dart:180`).
