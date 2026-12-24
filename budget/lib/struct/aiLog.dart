import 'dart:convert';
import 'dart:io';
import 'package:path_provider/path_provider.dart';

// What was sent to and received from the AI, newest last. Kept in a local file, not in
// the database, so it is not in Pecan's Drive backups (Android's own app backup can
// still include it). Payment message text is blanked before it gets here. The API key is never logged
// (headers are not recorded) and any copy of it inside a payload is redacted.
const int AI_LOG_MAX_ENTRIES = 200;
const int _AI_LOG_FIELD_LIMIT = 4000;

String redactAiSecret(String text, String secret) {
  if (secret.trim().length < 4) return text;
  return text.replaceAll(secret.trim(), "[redacted]");
}

String _clip(String text) => text.length <= _AI_LOG_FIELD_LIMIT
    ? text
    : text.substring(0, _AI_LOG_FIELD_LIMIT) + "…";

Future<File> _aiLogFile() async {
  final dir = await getApplicationSupportDirectory();
  return File("${dir.path}/aiActivityLog.json");
}

// Writes are chained so two quick calls cannot overwrite each other.
Future<void> _aiLogQueue = Future.value();

Future<List<Map<String, dynamic>>> readAiLog() async {
  try {
    final file = await _aiLogFile();
    if (!await file.exists()) return [];
    return List<Map<String, dynamic>>.from(
        (jsonDecode(await file.readAsString()) as List)
            .map((e) => Map<String, dynamic>.from(e)));
  } catch (e) {
    print("Error reading AI activity log: " + e.toString());
    return [];
  }
}

Future<void> appendAiLog({
  required String feature,
  required String model,
  required String request,
  String? response,
  String? error,
  required int milliseconds,
  String secret = "",
}) {
  _aiLogQueue = _aiLogQueue.then((_) async {
    try {
      final entries = await readAiLog();
      entries.add({
        "time": DateTime.now().toIso8601String(),
        "feature": feature,
        "model": model,
        "request": _clip(redactAiSecret(request, secret)),
        if (response != null) "response": _clip(redactAiSecret(response, secret)),
        if (error != null) "error": _clip(redactAiSecret(error, secret)),
        "milliseconds": milliseconds,
      });
      final trimmed = entries.length > AI_LOG_MAX_ENTRIES
          ? entries.sublist(entries.length - AI_LOG_MAX_ENTRIES)
          : entries;
      await (await _aiLogFile()).writeAsString(jsonEncode(trimmed));
    } catch (e) {
      print("Error writing AI activity log: " + e.toString());
    }
  });
  return _aiLogQueue;
}

Future<void> clearAiLog() {
  _aiLogQueue = _aiLogQueue.then((_) async {
    try {
      final file = await _aiLogFile();
      if (await file.exists()) await file.delete();
    } catch (e) {
      print("Error clearing AI activity log: " + e.toString());
    }
  });
  return _aiLogQueue;
}
