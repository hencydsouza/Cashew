---
name: pecan-project-layout
description: "Describes where code lives in the Pecan Flutter repo (budget/ app root, lib/pages vs widgets vs struct vs database, absolute imports, generated and vendored code, assets). Use when adding files, moving code, writing imports, adding assets, or running flutter/dart commands."
---

# Pecan project layout

- **The Flutter app is in `budget/`, not the repo root.** Run `flutter`/`dart` from `budget/` (CI does: `.github/workflows/build-release.yml`). The repo root holds `budget/`, `scripts/` (Windows .bat helpers), `promotional/`, `.github/`.
- **`budget/lib` is split by layer, not by feature:** `pages/` full screens, `widgets/` reusable UI, `struct/` non-UI logic, settings and global singletons, `database/` the drift layer. `main.dart`, `functions.dart` and `colors.dart` sit at the lib root.
- **Put new files directly in the layer folder.** Add a subfolder only for a tight family (`pages/homePage/`, `widgets/transactionEntry/`, `widgets/framework/`, `widgets/util/`). A subwidget used by one page stays in that page's file (`addTransactionPage.dart` holds 33 classes).
- **Internal imports are absolute `package:budget/...`** (about 2,270 vs 15 relative, and the relative ones are siblings only).
- **Generated files are never hand-edited:** `database/tables.g.dart` (build_runner) and `database/schema_versions.dart` ("DO NOT MODIFY"). Schema snapshots live in `budget/drift_schemas/drift_schema_vN.json`.
- **Vendored forks use the `-modified` suffix:** whole packages in `budget/packages/<name>-<version>-modified/` via `path:` dependencies (`pubspec.yaml:52-54`), single forked framework files in `lib/modified/` with the original header kept. Treat them as third-party code.
- **Assets are grouped by kind under `budget/assets/`** and each folder must be listed in `pubspec.yaml` `flutter.assets` (`:144-154`) or it will not load. Script-derived data goes in `generated/` subfolders.
- **Kotlin sources** are in `budget/android/app/src/main/kotlin/com/example/budget/` but declare `package com.budget.tracker_app`. Home-screen widgets are `*WidgetProvider.kt` classes registered as `<receiver>`s.
