import 'package:intl/intl.dart';

/// A preset recognises one app's CSV export and rewrites it into the importer's own
/// shape (header `date,amount,category`), so the normal import does the saving.
class ImportPreset {
  const ImportPreset({
    required this.name,
    required this.headers,
    required this.convert,
  });

  final String name;

  /// The exact header row of the export (compared case-insensitively).
  final List<String> headers;

  /// Takes the whole file (header row first) and returns it in the importer's shape.
  final List<List<String>> Function(List<List<String>> rows) convert;
}

const List<ImportPreset> importPresets = [buckwheatPreset];

const ImportPreset buckwheatPreset = ImportPreset(
  name: "Buckwheat",
  headers: ["amount", "comment", "commit_time"],
  convert: convertBuckwheat,
);

ImportPreset? detectImportPreset(List<String> header) {
  final cleaned = header.map((h) => h.trim().toLowerCase()).toList();
  for (final preset in importPresets) {
    if (cleaned.length == preset.headers.length &&
        List.generate(cleaned.length, (i) => cleaned[i] == preset.headers[i])
            .every((same) => same)) {
      return preset;
    }
  }
  return null;
}

// Buckwheat dates look like "12/1/26, 11:21 AM". en_US keeps AM/PM parsing independent of
// the app language.
final DateFormat _buckwheatDate = DateFormat("M/d/yy, h:mm a", "en_US");

/// Buckwheat amounts are all positive and all spending, so they are stored negative.
/// A cell that does not parse is passed through unchanged, so the importer reports that
/// row as skipped instead of the whole file failing.
List<List<String>> convertBuckwheat(List<List<String>> rows) {
  final out = <List<String>>[
    ["date", "amount", "category"]
  ];
  for (final row in rows.skip(1)) {
    if (row.length < 3) continue;
    final amount = row[0].trim();
    String date = row[2].trim();
    try {
      date = _buckwheatDate
          .parse(date.replaceAll(RegExp(r"[\u202F\u00A0]"), " "))
          .toIso8601String();
    } catch (_) {}
    out.add([
      date,
      amount.startsWith("-") ? amount.substring(1) : "-$amount",
      // A spend saved without a comment has no category name to import into
      row[1].trim().isEmpty ? "Other" : row[1].trim(),
    ]);
  }
  return out;
}

/// How one category name in the file is imported.
const String importPresetSkip = "~skip~";

/// Applies the user's choices: `mapping[name]` is the category name to import into (an
/// existing category's exact name, or the name itself to create it) or [importPresetSkip]
/// to drop those rows. The header row is kept.
List<List<String>> applyCategoryMapping(
    List<List<String>> rows, Map<String, String> mapping) {
  return [
    rows.first,
    for (final row in rows.skip(1))
      if (mapping[row[2]] != importPresetSkip)
        [row[0], row[1], mapping[row[2]] ?? row[2]],
  ];
}

/// Row count per category name (column 3 of the converted rows), in first-seen order.
Map<String, int> countCategories(List<List<String>> rows) {
  final counts = <String, int>{};
  for (final row in rows.skip(1)) {
    counts[row[2]] = (counts[row[2]] ?? 0) + 1;
  }
  return counts;
}

/// The default choice for a file category: an existing category with the same name
/// (ignoring case), otherwise the name itself, which creates it.
String defaultCategoryChoice(String name, Iterable<String> existingNames) {
  for (final existing in existingNames) {
    if (existing.trim().toLowerCase() == name.trim().toLowerCase()) {
      return existing;
    }
  }
  return name;
}
