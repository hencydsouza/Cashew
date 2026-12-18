# Toolchain upgrade plan (staged)

Status: plan written, first rung next. Date: 2026-12-18.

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
