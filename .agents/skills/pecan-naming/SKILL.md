---
name: pecan-naming
description: "Documents Pecan's Dart/Flutter naming conventions (lowerCamelCase files, Page/Popup/Entry suffixes, public State classes, drift Pk/Fk names, settings keys, enums). Use when naming or renaming files, classes, widgets, settings keys, DB columns or enum values in the Flutter app under budget/."
---

# Pecan naming conventions

- **Files and folders are lowerCamelCase**, not snake_case. The file name is the primary class with a lowercase first letter (`pages/addTransactionPage.dart` holds `AddTransactionPage`; 208 of 213 files). Snake_case files are vendored or generated (`database/schema_versions.dart`, `modified/reorderable_list.dart`, `firebase_options.dart`).
- **Screens end in `Page`.** `AddXPage` is the create/edit form and takes a nullable model (null means add). `EditXsPage` (plural) manages the list. Views are `XsListPage` or `XPage` (`pages/addBudgetPage.dart:50`, `pages/editBudgetPage.dart:64`).
- **Widget roles use a suffix or prefix:** `*Popup` for popup/sheet bodies, `Select*` for pickers, `*Entry` for list rows, `*Setting` (one row) and `*Settings` (a group), `open*()` for top-level functions that show a popup, sheet or page (`widgets/openPopup.dart:315`).
- **State classes are private (`_XState`) unless another file reaches them through a top-level `GlobalKey<XState>`.** Making one public signals an external caller (`widgets/navigationFramework.dart:278-300`, `main.dart` `appStateKey`). Key names are `<name>StateKey` or `<name>Key`.
- **Drift names:** Table classes are plural with a singular `@DataClassName` row type (`Wallets` becomes `TransactionWallet`). Primary keys are `<entity>Pk`, foreign keys `<entity>Fk`, key lists `<entity>Pks`/`<entity>Fks`. Colors use the British spelling `colour` in the schema (`database/tables.dart:250-344`).
- **Never rename persisted identifiers:** settings keys (lowerCamelCase strings in `struct/defaultPreferences.dart`) and the typos `BudgetReoccurence` / `reoccurrence` (`tables.dart:42,305`) are stored data. Renaming breaks existing installs.
- **Enums:** PascalCase type, lowerCamelCase values. DB enums are stored by index (`intEnum<>`), so add new values only at the end (`tables.dart:44-73,242`).
- **Top-level constants** are SCREAMING_SNAKE_CASE (`NAME_LIMIT`, `COLOUR_LIMIT`, `tables.dart:34-40`). File-private members start with `_`.
- **Internal identifiers keep the upstream "budget" naming** (package `budget`, applicationId `com.budget.tracker_app`). Pecan branding is used only in user-facing text and in new MethodChannels named `pecan/<snake_name>`.
