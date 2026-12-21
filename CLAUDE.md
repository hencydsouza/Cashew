# Pecan

Pecan is a Flutter/Dart personal budgeting app (a fork of Cashew). The app is in `budget/`; Android is the shipped platform.

## Building features: use the Pecan skills

Before building or changing a feature, load the matching `pecan-*` skill from `.agents/skills/` (also reachable as `.claude/skills/`) and follow it. They encode this codebase's conventions, so do not rely on general Flutter habits.

| You are doing | Load |
|---|---|
| Naming a file, class, setting key, column, enum | `pecan-naming` |
| Adding files, imports, assets, vendored code | `pecan-project-layout` |
| Building a screen, dialog, sheet, settings row, form | `pecan-ui-primitives` |
| Styling, colors, icons, responsive layout, animation | `pecan-theming-responsive` |
| Any user-visible string | `pecan-localization` |
| Adding or changing a setting, refreshing UI after a change | `pecan-settings-state` |
| Tables, queries, migrations | `pecan-drift-database` |
| Backup, sync, sign-in dependent cloud code, shared budgets | `pecan-sync-backup` |
| try/catch, logging, startup steps, async code | `pecan-errors-logging-async` |
| Version bump, tag, CI, toolchain | `pecan-release-ci` |
| App icon, accent palette, launcher aliases | `pecan-launcher-icon-aliases` |
| Firebase config, Pro gating, package names, lint/tests | `pecan-fork-gotchas` |
| Anything that calls an AI model, an AI tool, or shows chat answers | `pecan-ai-layer` |

A feature usually touches several: for example a new setting with UI needs `pecan-settings-state`, `pecan-ui-primitives` and `pecan-localization`. If you find the code and a skill disagree, fix whichever is wrong in the same change.

## Rules that are easy to break

- Run `flutter`/`dart` from `budget/`. Use Flutter 3.27.4 only for now (the dependency set and the Gradle/AGP/Kotlin chain are pinned to it). The toolchain is being upgraded in steps, see `docs/superpowers/specs/2026-12-18-toolchain-upgrade-plan.md`. Locally the SDK is `~/flutter-3.27.4`, a separate git worktree of `~/flutter`.
- Local builds, analyze and tests are heavy: run them through `~/.claude/bin/gg-test-lock.sh <agent-name> <command>` and one at a time.
- Every shipped commit bumps the `+N` in `budget/pubspec.yaml`. A release is the tag `v<versionName>-pecan.<N>` on the merge commit on `main`.
- Never commit `budget/android/key.properties` or a keystore.
- Do not regenerate translations from the CSV, and do not hand-edit generated files (`tables.g.dart`, `schema_versions.dart`).
- Keep `lib/firebase_options.dart` (Android block) and `android/app/google-services.json` pointing at the same Firebase project.
