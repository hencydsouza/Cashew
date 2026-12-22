import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiLangfuse.dart';
import 'package:budget/struct/aiLog.dart';
import 'package:budget/struct/aiObserve.dart';

// Writes each model call of a turn to the local activity log (the "AI activity" screen).
Future<void> activityLogObserver(AiTurn turn) async {
  for (final o in turn.observations) {
    if (o.type != AiObservationType.generation) continue;
    await appendAiLog(
      feature: turn.feature,
      model: o.model ?? "",
      request: aiJsonText(o.input),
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
