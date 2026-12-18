---
name: pecan-launcher-icon-aliases
description: "Explains Pecan's accent-following launcher icon (13 Android activity-aliases, MethodChannel pecan/launcher_icon, shared vector adaptive icon with monochrome layer) and the five places a color must be kept in sync. Use when changing the app icon, the accent palette, launcher aliases, or running flutter_launcher_icons."
---

# Pecan launcher icon aliases

- **The launcher icon is one `<activity-alias>` per accent hue** (13), named `.Icon<Hue>`, each with its own `@mipmap/ic_launcher_<hue>`. Exactly one ships `enabled="true"` (terracotta). `MainActivity` has no LAUNCHER intent-filter of its own (`android/app/src/main/AndroidManifest.xml:74-151`).
- **A hue exists in five places that must stay in sync:**
  1. the `<activity-alias>` in `AndroidManifest.xml`
  2. the `icons` list in `kotlin/com/example/budget/MainActivity.kt`
  3. `_launcherIconHues` (plus the `slate` fallback) in `lib/struct/launcherIcon.dart`
  4. `ic_bg_<hue>` in `res/values/ic_pecan_colors.xml`
  5. `res/mipmap-anydpi-v26/ic_launcher_<hue>.xml` (plus a 192px legacy `mipmap-xxxhdpi/ic_launcher_<hue>.png` for API below 26)
- **Switching is runtime:** `syncLauncherIcon()` maps `appStateSettings["accentColor"]` to the nearest hue (saturation under 0.18 gives `slate`) and calls the `pecan/launcher_icon` `setIcon {name}` method. It runs after each MaterialApp build in `main.dart`, once per process per hue (`launcherIcon.dart:44-61`), and uses `getPlatform(ignoreEmulation: true)` because it needs the real OS.
- **The OS alias state is the source of truth, not a saved setting.** Do not persist the chosen icon in `appStateSettings`: settings travel in Drive backups, so a restored value could disagree with the real launcher state. `MainActivity` enables the target alias first, then disables the others, and only touches aliases whose effective state differs (`DONT_KILL_APP`), so repeating a call is harmless.
- **Adaptive icons share vector layers:** `res/drawable/ic_pecan_fg.xml` (cream ring + pecan) and `ic_pecan_mono.xml` (Android 13 themed icon). Only the background color differs per alias.
- **The raster assets** (legacy `ic_launcher.png`, iOS AppIcon set, web icons, `assets/icon/*`, `promotional/icons/icon.png`) are static terracotta renders. They do not follow the accent.
- **`flutter_launcher_icons` (`pubspec.yaml:106-116`) would likely overwrite the hand-written adaptive XML** and bring PNG layers back. Do not run it without checking.
