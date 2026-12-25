---
name: pecan-drift-database
description: "Documents Pecan's drift/SQLite conventions: FinanceDatabase query methods, UUID Pk/Fk tables, createOrUpdate shape, delete logs for sync, list/enum converters, batches, and the schema-bump procedure. Use when adding or changing tables, columns, queries, migrations or anything in budget/lib/database."
---

# Pecan drift database

- **All SQL is a method on `FinanceDatabase`** in `database/tables.dart` and is reached through the global `database` (`struct/databaseGlobal.dart:6`). There is no DAO or repository layer, and no `select()` outside `lib/database`. Methods are named `watch*` (Stream for the UI), `get*` (Future), `createOrUpdate*` and `delete*`; reorders use `move*`/`shift*`.
- **Synced tables use a text UUID primary key** `<entity>Pk` with `text().clientDefault(() => uuid.v4())()`, foreign keys `<entity>Fk` with `.references(Table, #entityPk)`, and a `dateTimeModified` column that sync depends on (`tables.dart:240-283`). `AppSettings` is the one exception (int `settingsPk`, always 0).
- **`createOrUpdate*` follows one shape:** trim the name, set `dateTimeModified: Value(DateTime.now())`, `toCompanion(true)`, set the Pk to `Value.absent()` when `insert: true`, write with `InsertMode.insertOrReplace`. Callers pass `insert: widget.x == null` (`tables.dart:2734-2845`).
- **Every user-facing delete calls `createDeleteLog(DeleteLogType.X, pk)` before deleting,** so sync can replay the tombstone (`tables.dart:2671-2721`). Sync-only writers skip it on purpose. A new synced table must enable syncing, create delete logs in every delete, and update `processSyncLogs` and `syncData` (`tables.dart:675-678`).
- **List and enum-list columns** use `TypeConverter<List<X>, String>` classes (`*ListInColumnConverter`) attached with `.map(const ...)`. Single enums use `intEnum<T>()`. New enum values go at the end only (`tables.dart:132-212,223-235`).
- **Multi-row writes use `batch((batch) {...})`** (about 33 sites). Explicit `transaction()` is nearly unused, so multi-step deletes are not atomic.
- **Schema change procedure:** bump `schemaVersionGlobal` (currently 49), run `dart run build_runner build`, dump `drift_schemas/drift_schema_v<N>.json`, regenerate `lib/database/schema_versions.dart` with `drift_dev schema steps`, then add a `fromXToY` step in `migrationSteps(...)`. Wrap each `addColumn` in its own try/catch that prints "Migration Error: ..." because restoring a newer backup can leave columns already present. Backfills go in `beforeOpen` gated on `versionBefore` (`tables.dart:29,866-1260`, `README.md:236-252`).
- **`dart run build_runner build` needs `build_runner` 2.4.13+ and `frontend_server_client` 4+ on Dart 3.6** (older ones look for a snapshot the SDK no longer ships). `build.yaml` sets `generate_manager: false` so `tables.g.dart` does not grow by thousands of unused lines.
- **`PaymentSuggestions` is device-local on purpose:** not synced, no delete logs. It still travels in backups with the rest of the database file.
- **Log migration errors with `print(e.toString());`** (with parentheses). The older steps once had `print(e.toString);`, which printed the closure instead of the message. That was fixed, so do not reintroduce it.
