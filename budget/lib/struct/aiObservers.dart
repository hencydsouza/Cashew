import 'dart:convert';

import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiLangfuse.dart';
import 'package:budget/struct/aiLog.dart';
import 'package:budget/struct/aiObserve.dart';

// A payment message is deleted from the database once it is read, so the activity log
// does not keep its text either: the request is logged with the message blanked.
Object? withoutMessageText(Object? input) {
  if (input is! List) return input;
  return [
    for (final message in input)
      if (message is Map && message["role"] == "user")
        {...message, "content": _blankMessage(message["content"])}
      else
        message
  ];
}

String _blankMessage(Object? content) {
  try {
    final body = jsonDecode(content.toString());
    if (body is Map && body.containsKey("message"))
      return jsonEncode({...body, "message": "[not kept]"});
  } catch (_) {}
  return "[not kept]";
}

// Writes each model call of a turn to the local activity log (the "AI activity" screen).
Future<void> activityLogObserver(AiTurn turn) async {
  for (final o in turn.observations) {
    if (o.type != AiObservationType.generation) continue;
    await appendAiLog(
      feature: turn.feature,
      model: o.model ?? "",
      request: aiJsonText(turn.feature == "suggestions"
          ? withoutMessageText(o.input)
          : o.input),
      response:
          o.error == null && o.output != null ? aiJsonText(o.output) : null,
      error: o.error,
      milliseconds: o.milliseconds,
      secret: turn.secrets.isEmpty ? "" : turn.secrets.first,
    );
  }
}

// Always the activity log; tracing too when the user has switched it on and filled it in.
Future<List<AiObserver>> defaultAiObservers() async {
  final observers = <AiObserver>[activityLogObserver];
  if (aiTracingEnabled) {
    final config = await loadLangfuseConfig();
    if (config.isComplete) observers.add(langfuseObserver(config));
  }
  return observers;
}
