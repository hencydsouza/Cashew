import 'package:budget/database/tables.dart';
import 'package:budget/struct/databaseGlobal.dart' as global;
import 'package:budget/struct/importPresets.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/importCSV.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aiFinanceFixture.dart' show insertCategory, insertWallet;

Map<String, dynamic> _column(int index) => {"setHeaderIndex": index};

void main() {
  testWidgets("preset rows are saved into the chosen account, not the current one",
      (tester) async {
    final db = FinanceDatabase(NativeDatabase.memory());
    global.database = db;
    appStateSettings = {"selectedWalletPk": "bank", "font": "Avenir"};
    int? errors;

    await tester.runAsync(() async {
      await insertWallet(db, "bank", "Bank", "INR", 0);
      await insertWallet(db, "cash", "Cash", "INR", 1);
      await insertCategory(db, "food", "Food", 0);
      final rows = applyCategoryMapping(
        convertBuckwheat([
          ["amount", "comment", "commit_time"],
          ["476.28", "Meds", "12/1/26, 11:21 AM"],
          ["85", "Lunch", "12/1/26, 3:05 PM"],
          ["142", "Movie", "12/18/26, 4:45 PM"],
        ]),
        {"Lunch": "Food", "Movie": importPresetSkip},
      );
      await tester.pumpWidget(MaterialApp(
        home: Material(
          child: ImportingEntriesPopup(
            assignedColumns: {
              "date": _column(0),
              "amount": _column(1),
              "category": _column(2),
              "name": _column(-1),
              "note": _column(-1),
              "wallet": _column(-1),
            },
            dateFormat: "",
            fileContents: rows,
            walletPk: "cash",
            next: (numberOfErrors) => errors = numberOfErrors,
          ),
        ),
      ));
      for (int i = 0; i < 50 && errors == null; i++) {
        await Future.delayed(Duration(milliseconds: 20));
      }

      expect(errors, 0);
      final saved = await db.select(db.transactions).get();
      saved.sort((a, b) => a.dateCreated.compareTo(b.dateCreated));
      expect(saved.map((t) => t.amount), [-476.28, -85]);
      expect(saved.map((t) => t.walletFk).toSet(), {"cash"});
      expect(saved.every((t) => !t.income && t.paid), true);
      expect(saved.last.dateCreated, DateTime(2026, 12, 1, 15, 5));
      expect(saved.last.categoryFk, "food");
      final names = (await db.select(db.categories).get()).map((c) => c.name);
      expect(names.toSet(), {"Food", "Meds"});
      await tester.pumpWidget(SizedBox());
      await db.close();
    });
  });
}
