# Toolchain upgrade plan (staged)

Status: rung 1 (Flutter 3.24.5) released as `v5.4.4-pecan.11` (build 5.4.4+426). Rung 2 (3.27.4, build 5.4.4+427) built and signed, in a draft PR awaiting the owner's phone test. Next: rung 3 (3.29.3). Date: 2026-12-18.

## Rung log

### Rung 2: Flutter 3.24.5 to 3.27.4 (Dart 3.6), built, awaiting phone test
Android toolchain still unchanged. Only one thing broke: Flutter 3.27 removed `hashValues`, used by `flutter_sticky_header` 0.6.5 and its dependency `value_layout_builder` 0.3.1. Fix: `flutter_sticky_header` ^0.7.0 (pulls `value_layout_builder` 0.4.0). Analyzer: no errors, 630 warnings and infos. Debug and signed release builds pass locally; build 5.4.4+427; CI pin 3.27.4.

### Rung 1: Flutter 3.19.6 to 3.24.5 (Dart 3.5), done
Android toolchain unchanged (Gradle 7.5, AGP 7.3.1, Kotlin 1.9.0, Java 17). Needed:
- `intl` ^0.19.0 (pinned by `flutter_localizations` from 3.22).
- `carousel_slider` ^5.1.2 (Flutter 3.24 added its own `CarouselController`).
- `device_preview` ^1.2.0 (old one used removed theme APIs).
- `home_widget` 0.7.x (0.5 broke on a new Flutter API; 0.8+ needs compileSdk 35; 0.9+ pulls `androidx.work` 2.11 which needs AGP 8.6).
- `dependency_overrides: win32 '>=5.5.4 <5.11.0'` (win32 5.0.x used a type removed in Dart 3.5; 5.11+ needs Dart 3.7).
- `android/build.gradle`: every plugin module compiled against SDK 34 (release build of `flutter_charset_detector_android` failed on `android:attr/lStar`).
- Analyzer: no errors, 287 deprecation warnings and infos. CI pin changed to 3.24.5.
- Verified: debug and signed release build locally under the gg lock, CI build from the tag. Not yet verified: runtime behavior on the phone.

Lessons for later rungs: raising the Android Gradle plugin is its own change, so keep it separate from Flutter bumps. Probe candidate package versions against the target Dart version before choosing them (`pub.dev/api/packages/<name>` lists each version's SDK range).

## Why

Pecan is pinned to Flutter 3.19.6 (Dart 3.3), Gradle 7.5, AGP 7.3.1, Kotlin 1.9.0, Java 17. The pin was needed to build at all (see `pecan-fork-gotchas`, `pecan-release-ci`). It now blocks the AI work from using current packages and leaves the project on a two-year-old toolchain:

- `flutter_chat_ui` 2.x needs Dart 3.8; `dart_mcp` and `mcp_client` Dart 3.7; `dartantic_ai` Dart 3.10; `flutter_ai_toolkit` Dart 3.13; current `openai_dart` Dart 3.12.
- Security and bug fixes in Flutter, Gradle, AGP and plugins.

It is not strictly required for the first AI version (see the foundation doc). It is a separate project, done first by decision of the owner.

## Goals

- Reach a current stable Flutter in steps, with a release APK that behaves as it does today.
- Keep each step shippable or revertable.
- Record what each step needed, and update CI and the skills at the end.

## Non-goals

- No feature work during the upgrade. No unrelated refactors.
- No iOS or web upgrade work beyond not breaking them knowingly.

## Why staged

An earlier attempt jumped straight to Flutter 3.50 with AGP 9 and Gradle 9. It hit many unrelated problems at once and never produced a working build. Stepping through versions keeps each set of failures small.

## The ladder

Flutter and Dart pairs (local tags exist for each): 3.19.6 (Dart 3.3, today), 3.24.5 (Dart 3.5), 3.27.4 (Dart 3.6), 3.29.3 (Dart 3.7), 3.32.8 (Dart 3.8), 3.35.7 (Dart 3.9). Plan: climb to 3.29, evaluate, then decide on 3.32 or beyond. Stop a rung early if the cost explodes. Each rung is its own branch and PR.

## Procedure per rung

1. Check out the next Flutter version as a separate git worktree of `~/flutter` (the main SDK is untouched). Use the matching Java and the Gradle/AGP/Kotlin that Flutter's template for that version uses.
2. `flutter pub get`, then `flutter pub upgrade` within constraints, then raise constraints only where a package must move.
3. Fix compile errors and deprecations that break the build.
4. Build a debug APK through `~/.claude/bin/gg-test-lock.sh` (one build at a time).
5. Build a signed release APK locally with `key.properties`, then install it on the phone.
6. Smoke test on the phone (checklist below).
7. Bump `+N` in `pubspec.yaml`, update CI `flutter-version`, merge, tag a release, confirm CI.
8. Update `pecan-release-ci`, `pecan-fork-gotchas` and `CLAUDE.md` with the new pin when the ladder is done.

## Known issues from the earlier attempt (to expect)

- Gradle/AGP: `jcenter()` removed, plugins without a `namespace`, imperative Flutter plugin apply (`flutter-gradle-plugin`), JVM target mismatch between Java and Kotlin, `compileSdk` raised by plugins, Java heap too small for Jetify (`org.gradle.jvmargs`).
- Plugins that no longer compile: `system_theme` (jcenter, fixed in 3.3.0), `flutter_timezone` (needs 4.x), `google_sign_in_android`, `flutter_plugin_android_lifecycle` (v1 embedding), `file_picker` git fork (old v1 embedding).
- Dart API breaks: `carousel_slider` 5.x (`CarouselController` name clash), `flutter_sticky_header` (`hashValues`), `home_widget` (new parameters), `value_layout_builder` (pulled in transitively).
- `intl`: from Flutter 3.22 on, `flutter_localizations` pins `intl` 0.19+, so `intl: ^0.18.1` must be raised (and `easy_localization` checked).
- The `file_picker` git fork was replaced by the hosted package in the earlier attempt. Check whether the fork's behavior (issue 1404) is actually needed.

## Risks

- There are no automated tests, so regressions show up only by hand. Several packages change major versions.
- Release signing, Firebase, Google sign-in and the accent launcher icon are Android-specific and must be rechecked each rung.
- The local machine crashes under parallel builds: always use the gg test lock, one command at a time.

## Phone smoke test (every rung)

Install over the existing app, then check: app starts, no startup error screen; Google sign-in works; add, edit and delete a transaction; budgets and charts render; backup to Drive and a restore; change the accent color and see the launcher icon follow; a home-screen widget; a notification; file import and export; light and dark mode.

## Done when

The latest rung's release APK passes the smoke test, CI builds it from a tag, and docs, skills and `CLAUDE.md` state the new pins.

## Left to the builder

Exact package versions per rung, whether to use the Flutter-generated Gradle template or edit in place, how many rungs to take.
