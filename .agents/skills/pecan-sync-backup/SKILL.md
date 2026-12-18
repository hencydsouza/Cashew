---
name: pecan-sync-backup
description: "Describes Pecan's Google Drive backup, multi-device sync and Firestore shared-budget flows (db file upload, SyncLog/DeleteLog replay, cloud-function guard flags, firebaseGetDBInstance). Use when changing backup, restore, sync, sign-in dependent cloud code, or shared budgets."
---

# Pecan backup, sync and shared budgets

- **Backup copies the whole SQLite file:** it uploads `db.sqlite` to the Google Drive `appDataFolder`. Restore calls the platform-conditional `overwriteDefaultDB(bytes)`, sets `databaseJustImported`, resets `dateOfLastSyncedWithClient`, and asks the user to restart (`database/platform/native.dart:10-45`, `widgets/importDB.dart:41-53`). Call `cancelAndPreventSyncOperation()` before importing.
- **Settings travel with the DB:** `backupSettings()` copies the settings JSON into the `AppSettings` row before a backup. After a restore, `initializeSettings` reads it back (`struct/settings.dart:36-60,324-333`).
- **Multi-device sync** downloads each other device's backup into a temp `constructDb('syncdb')`, collects changes with `getAllNew*(lastSynced)` plus `DeleteLog`s, sorts them by time and applies them with `database.processSyncLogs`. Every synced entity type goes through the same block (`struct/syncClient.dart:320-518`).
- **Cloud functions avoid overlapping runs with module-level flags,** not locks: `canSyncData`, `runningCloudFunctions`, `errorSigningInDuringCloud`. Each cloud function starts with early-return guards and must reset any flag it set on every exit path, including `catch` (`syncClient.dart:175-244`, `widgets/navigationFramework.dart:303-353`).
- **`runAllCloudFunctions` runs steps in order** and retries once after `refreshGoogleSignIn()` on a 401 or `PlatformException`.
- **Auto-sync triggers** from a `StreamGroup` of table watch streams calling `createSyncBackup(changeMadeSync: true)` (`tables.dart:7381-7395`).
- **Firestore is used only for shared budgets**, under `budgets/{sharedKey}/transactions`, through `firebaseGetDBInstance()` which returns `FirebaseFirestore?`. Callers must bail out when it is null (`struct/firebaseAuthGlobal.dart:20-63`, `struct/shareBudget.dart`). Local writes push to Firestore only when `updateSharedEntry` is true and `appStateSettings["sharedBudgets"]` is on.
- **A Firebase Auth user only appears when a shared-budget feature runs.** Plain Google sign-in for Drive does not create one.
