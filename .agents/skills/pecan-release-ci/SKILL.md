---
name: pecan-release-ci
description: "Describes how Pecan versions, tags, builds and releases (pubspec +build bump, v<version>-pecan.<N> tags, the single GitHub Actions workflow, pinned Flutter 3.27.4 toolchain, keystore secrets). Use when bumping versions, cutting a release, changing CI or touching the Gradle/AGP/Flutter toolchain."
---

# Pecan release and CI

- **Every Pecan commit bumps the `+N` build number** in `budget/pubspec.yaml` `version:` (`5.4.4+424`) and puts `X.Y.Z+N` in the commit subject. N becomes Android's versionCode, so it must always increase for installs-over-existing to work.
- **A release is a git tag `v<versionName>-pecan.<N>`** pushed on the bump commit (`v5.4.4-pecan.9`). The tag fires the signed APK + AAB build and creates the GitHub Release (`.github/workflows/build-release.yml:6-7,63-71`). The tag suffix N is not the build number. Read the build number from pubspec.
- **There is one workflow,** `build-release.yml`. It builds only (no `flutter analyze` or `flutter test`). Pushes to `main` also build, only to seed the Gradle and Flutter caches for tag runs.
- **The toolchain is pinned as a set:** Flutter 3.27.4 (Dart 3.6), Gradle 7.5, AGP 7.3.1, Kotlin 1.9.0, Java 17. Do not raise one without the others (`build-release.yml:28-33`, `budget/android/build.gradle`, `gradle-wrapper.properties`). Newer Flutter fails on this dependency set.
- **Signing comes from secrets** `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD` (alias `pecan`), decoded into `budget/android/key.properties` at build time. `key.properties` is gitignored and must never be committed (`budget/android/.gitignore:11`). The same key must be used for every release, or updates will not install over earlier builds.
- **Commit messages use Conventional Commit prefixes** (`feat:`, `fix:`, `ci:`, `chore:`). Work lands through a PR and squash merge, then the tag is created on the merge commit on `main`.
- **`scripts/*.bat` and the README's manual release flow are upstream leftovers.** Releases go through tags and CI.
