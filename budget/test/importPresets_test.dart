import 'package:budget/struct/importPresets.dart';
import 'package:csv/csv.dart';
import 'package:flutter_test/flutter_test.dart';

// Rows copied from a real Buckwheat export (all eight categories, decimals, 12-hour clock).
const _sample = '''amount,comment,commit_time
476.28,Meds,"12/1/26, 11:21 AM"
85,Lunch,"12/1/26, 3:05 PM"
40,Snacks,"12/1/26, 3:08 PM"
233,Utility,"12/5/26, 9:51 AM"
90,Dinner,"12/6/26, 9:52 PM"
174.60,Snacks,"12/10/26, 11:14 AM"
85,Breakfast,"12/12/26, 12:37 PM"
1048,Clothes,"12/17/26, 1:23 PM"
142,Movie,"12/18/26, 4:45 PM"
''';

List<List<String>> _rows() =>
    CsvToListConverter().convert(_sample, eol: '\n', shouldParseNumbers: false);

void main() {
  test("the Buckwheat header is detected, other headers are not", () {
    expect(detectImportPreset(_rows().first), same(buckwheatPreset));
    expect(detectImportPreset(["Amount ", "Comment", "Commit_Time"]),
        same(buckwheatPreset));
    expect(detectImportPreset(["date", "amount", "category"]), isNull);
    expect(detectImportPreset(["amount", "comment"]), isNull);
  });

  test("amounts become negative, dates keep their time of day", () {
    final out = buckwheatPreset.convert(_rows());
    expect(out.first, ["date", "amount", "category"]);
    expect(out.length, 10); // header + 9 rows
    expect(out[1], ["2026-12-01T11:21:00.000", "-476.28", "Meds"]);
    expect(out[2][0], "2026-12-01T15:05:00.000"); // 3:05 PM
    expect(out[2][1], "-85");
    expect(out[7][0], "2026-12-12T12:37:00.000"); // 12:37 PM is noon, not midnight
    expect(out[6][1], "-174.60");
  });

  test("a no-break space before AM/PM (newer Android) still parses", () {
    final out = convertBuckwheat([
      ["amount", "comment", "commit_time"],
      ["10", "Lunch", "12/3/26, 1:31\u202FPM"],
    ]);
    expect(out[1][0], "2026-12-03T13:31:00.000");
  });

  test("a spend without a comment goes to Other, not a nameless category", () {
    final out = convertBuckwheat([
      ["amount", "comment", "commit_time"],
      ["10", " ", "12/3/26, 1:31 PM"],
    ]);
    expect(out[1][2], "Other");
  });

  test("a cell that does not parse is passed through, not thrown", () {
    final out = convertBuckwheat([
      ["amount", "comment", "commit_time"],
      ["10", "Lunch", "not a date"],
    ]);
    expect(out[1], ["not a date", "-10", "Lunch"]);
  });

  test("categories are counted, defaulted to existing names, mapped and skipped",
      () {
    final out = buckwheatPreset.convert(_rows());
    final counts = countCategories(out);
    expect(counts.keys.toSet(), {
      "Meds", "Lunch", "Snacks", "Utility", "Dinner", "Breakfast", "Clothes",
      "Movie"
    });
    expect(counts["Snacks"], 2);

    expect(defaultCategoryChoice("Lunch", ["Food", "lunch "]), "lunch ");
    expect(defaultCategoryChoice("Movie", ["Food"]), "Movie");

    final mapped = applyCategoryMapping(out, {
      "Lunch": "Food",
      "Snacks": "Food",
      "Meds": importPresetSkip,
    });
    expect(mapped.length, 9); // header + 9 rows - the 1 skipped Meds row
    expect(mapped.map((r) => r[2]).where((c) => c == "Food").length, 3);
    expect(mapped.any((r) => r[2] == "Meds"), false);
    expect(mapped.any((r) => r[2] == "Utility"), true); // unmapped names pass through
  });
}
