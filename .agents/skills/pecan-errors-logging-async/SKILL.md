---
name: pecan-errors-logging-async
description: "Covers Pecan's error handling, logging and async conventions (print-based logging via captureLogs, untyped catch, string throws, snackbar vs popup, openLoadingPopupTryCatch, _trace startup wrapper, Debouncer/Throttler). Use when writing try/catch, reporting errors to the user, adding logs, startup steps or async code in the Flutter app."
---

# Pecan errors, logging and async

- **Logging is plain `print()`.** `main()` runs inside `captureLogs(...)`, which routes every print to `logService` (in-app buffer only when the `logging` setting is on) and also to the console/logcat. No logger package and no `debugPrint` (`struct/logging.dart:23-62`). Uncaught zone errors are logged as `UNCAUGHT ERROR`.
- **Catch blocks are untyped `catch (e)`** with `print("Error <doing X>: " + e.toString())`, then a fallback value. Typed `on X catch` and stack traces are rare (169 vs 2 vs 1).
- **Errors are thrown as strings:** `throw "message"`. Some strings are sentinel keys compared at the catch site, such as `"category-no-longer-exists"` (`database/tables.dart:3497`, `pages/addTransactionPage.dart:603`). Only startup code uses a typed exception (`StartupFailure`, `main.dart:63`).
- **Show errors to the user two ways:** `openSnackbar(SnackbarMessage(title: "...-error".tr(), description: e.toString(), icon: ...))` for non-blocking errors, and a blocking `openPopup(... description: "hint-key".tr() + "\n" + e.toString())` when the user must act (`widgets/accountAndBackup.dart:177-186`, `widgets/importCSV.dart:204-210`).
- **Wrap user-started async work in `openLoadingPopupTryCatch(...)`,** which shows a spinner, pops it on success or failure, prints the error and shows a snackbar. Prefer it over `loadingIndeterminateKey.currentState?.setVisibility(...)`, where every branch must remember to hide it (`widgets/openPopup.dart:486-515`).
- **Each awaited init step in `main()` goes through `_trace("<step>", () => ...)`,** which logs `[startup] step: start/ok/FAILED`, arms an 8-second hang watchdog and raises `StartupFailure`, shown by `StartupErrorScreen` instead of a silent splash (`main.dart:45-138`). View with `adb logcat -s flutter`.
- **Async is plain sequential `await`.** `Future.wait` is rare, and `unawaited` is not used.
- **Rate-limit with the house helpers:** `Debouncer(milliseconds: N).run(cb)` (`widgets/util/debouncer.dart`) and `Throttler(duration:).canProceed()` (350 ms, `struct/throttler.dart`). Do not add a package.
- **The only isolate use** is `compute(calculatePoints, ...)` for the home line graph (`pages/homePage/homePageLineGraph.dart:200`).
