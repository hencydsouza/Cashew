---
name: pecan-fork-gotchas
description: "Lists Pecan-specific traps in this Cashew fork (upstream internal names, firebase_options vs google-services.json, the premiumPopupEnabled flag, stale translation source, unresolved flutter_lints, placeholder test). Use when something that works upstream breaks here, or before touching Firebase config, Pro gating, package names, lint setup or tests."
---

# Pecan fork gotchas

- **Internal names stay upstream.** Dart package `budget`, applicationId `com.budget.tracker_app`, Kotlin files in `kotlin/com/example/budget/` that declare `package com.budget.tracker_app` (`android/app/build.gradle:44`). Rebranding these breaks imports and signing. Branding changes belong in user-facing strings, the manifest label and icons.
- **`lib/firebase_options.dart` (Android block) must match `android/app/google-services.json`.** Android creates the default Firebase app natively from the JSON. A Dart `Firebase.initializeApp(options)` for a different project throws `[core/duplicate-app]` and leaves the app on the splash screen. Update both together, from the same Firebase project (`pecan-207e7`).
- **Google sign-in needs the release key's SHA-1/SHA-256 registered** on the Firebase Android app, and the downloaded `google-services.json` must contain `oauth_client` entries. Sign-in failures surface the raw error in the snackbar (`widgets/accountAndBackup.dart:180`).
- **All features are unlocked** with `bool premiumPopupEnabled = false;` (`pages/premiumPage.dart:29`). Every gate goes through `hidePremiumPopup()`. The purchase code is intact. Restore the paywall by setting it back to `kIsWeb == false`.
- **`assets/translations/translations.csv` is stale.** Do not regenerate the JSON (see `pecan-localization`).
- **`analysis_options.yaml:10` includes `package:flutter_lints/flutter.yaml`,** but `flutter_lints` is not a dependency, so the include does not resolve and no custom lint rules apply.
- **`test/widget_test.dart` is the untouched counter template** with `pumpWidget` commented out. It cannot pass and is not a testing convention. CI never runs tests or analyze.
- **Build with Flutter 3.27.4,** not the newest SDK (see `pecan-release-ci`). The toolchain climbs in steps (3.19.6, 3.24.5, 3.27.4 done, next 3.29...); do not jump ahead of the ladder in `docs/superpowers/specs/2026-12-18-toolchain-upgrade-plan.md`. A jump straight to the newest Flutter once failed in many unrelated ways.
- **Toolchain workarounds that must stay until the parents catch up:** `dependency_overrides: win32` capped below 5.11 in `pubspec.yaml` (Dart 3.5 removed a type old win32 used), `home_widget` capped below 0.8 (0.8 needs compileSdk 35, 0.9 needs AGP 8.6), and `android/build.gradle` forcing `compileSdkVersion 34` on every plugin module (old plugins such as `flutter_charset_detector_android` fail resource linking otherwise). `intl` is `^0.19` because `flutter_localizations` pins it from Flutter 3.22.
- **Cleartext http is allowed on Android** (`usesCleartextTraffic="true"` in `AndroidManifest.xml`) so a self-hosted AI server on `http://` can connect. Everything else must still use https; do not rely on the flag for anything but the user-typed AI address.
