---
name: pecan-settings-state
description: "Explains Pecan's state model: the global appStateSettings map, defaults in getDefaultPreferences, updateSettings refresh flags, GlobalKey refreshState, StreamBuilder over drift streams, and Provider usage. Use when adding or changing a setting, persisting a preference, or refreshing UI after a state change."
---

# Pecan settings and state

- **All preferences live in one untyped global map**, `appStateSettings["key"]`, read directly by string literal (1,574 reads). There are no typed getters or models (`struct/settings.dart:26`).
- **To add a setting, add its default to `getDefaultPreferences()`** in `struct/defaultPreferences.dart` with a short comment if non-obvious. Existing installs fill missing keys from defaults automatically. A changed default does not affect existing users. Changing a value's shape needs an `attemptToMigrate*` function called from `initializeSettings()`.
- **Defaults must be JSON-encodable** (bool, num, String, List, Map). The whole map is saved as JSON to SharedPreferences. Store colors as hex strings, as `accentColor` does.
- **Write only through `updateSettings(key, value, updateGlobalState: ..., pagesNeedingRefresh: [...])`** (`settings.dart:162-209`). `updateGlobalState` must be stated at every call. `true` rebuilds the MaterialApp (theme, font, Material You) and only fires if the value changed. `false` plus `pagesNeedingRefresh` takes tab indexes 0 home, 1 transactions, 2 budgets, 3 settings. `setStateAllPageFrameworks: true` rebuilds every PageFramework.
- **Direct `appStateSettings["x"] = ...` writes** are limited to `settings.dart` and `defaultPreferences.dart` during init and migration.
- **Pages other code must refresh** get a top-level `GlobalKey<XState>` declared in `widgets/navigationFramework.dart:278-300`, a public State class and `void refreshState() { setState(() {}); }`. Callers use `xKey.currentState?.refreshState()`.
- **Database data is reactive** via `StreamBuilder(stream: database.watchX(...))` with no store or cache layer. `provider` is used only for `AllWallets` and `SelectedWalletPk` (`widgets/watchAllWallets.dart:14-43`).
- **Process-wide runtime flags** are plain top-level variables in the file that owns them (`syncClient.dart:175-179`, `premiumPage.dart:29`), not a central store. After restore, import or sign-in changes, call `restartAppPopup(context)` (`functions.dart:925-955`).
- **Never store a secret in `appStateSettings`.** The whole map is copied into the database and uploaded in Drive backups. Keep keys and tokens in `flutter_secure_storage` (the AI API key does this through `struct/aiConfig.dart`).
