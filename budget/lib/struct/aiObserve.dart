import 'dart:async';
import 'dart:convert';
import 'dart:math';

// What happened during one AI "turn" (one question and everything it caused), recorded in
// one place so the activity log, the chat screen and tracing all read the same facts.
//
// The framework (LangChain.dart) has no callback hooks, so the model and the tools report
// to the turn that is running through a Zone value instead of threading it through every call.

enum AiObservationType { generation, tool }

class AiObservation {
  final AiObservationType type;
  final String name;
  final DateTime start;
  final DateTime end;
  final Object? input; // tool arguments, or the messages sent to the model
  final Object? output; // tool result text, or the model's reply
  final String? error;
  final String? model;
  final Map<String, int>? usage; // input / output / total tokens
  const AiObservation({
    required this.type,
    required this.name,
    required this.start,
    required this.end,
    this.input,
    this.output,
    this.error,
    this.model,
    this.usage,
  });
  int get milliseconds => end.difference(start).inMilliseconds;
}

final Random _random = Random.secure();
String _hex(int bytes) => List.generate(
        bytes, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, "0"))
    .join();

class AiTurn {
  AiTurn({
    required this.feature,
    required this.input,
    this.sessionId,
    List<String> secrets = const [],
  }) : secrets = List.of(secrets);

  final String feature; // "chat", "test", ...
  final Object? input;
  final String? sessionId;
  final DateTime start = DateTime.now();
  final String traceId = _hex(16); // 32 hex chars, OpenTelemetry trace id
  final String rootSpanId = _hex(8); // 16 hex chars
  // Anything in here (the API key) is replaced by [redacted] before it leaves this object.
  final List<String> secrets;
  final List<AiObservation> observations = [];
  Object? output;
  String? error;
  DateTime? end;
  // Lets the chat screen show tool calls as they finish.
  void Function(AiObservation observation)? onObservation;

  static final Object _zoneKey = Object();
  static AiTurn? get current => Zone.current[_zoneKey] as AiTurn?;

  Future<T> run<T>(Future<T> Function() body) =>
      runZoned(body, zoneValues: {_zoneKey: this});

  void add(AiObservation observation) {
    observations.add(observation);
    onObservation?.call(observation);
  }

  String redact(String text) {
    for (final secret in secrets) {
      if (secret.trim().length >= 4)
        text = text.replaceAll(secret.trim(), "[redacted]");
    }
    return text;
  }
}

// Receives a finished turn. Must not throw into the caller: see observeAiTurn.
typedef AiObserver = Future<void> Function(AiTurn turn);

// Runs [body] as one turn: model and tool calls inside it report to the turn, then every
// observer gets the finished turn, whether it succeeded or failed.
Future<T> observeAiTurn<T>(
  AiTurn turn,
  Future<T> Function() body, {
  required List<AiObserver> observers,
  Object? Function(T result)? outputOf,
}) async {
  try {
    final result = await turn.run(body);
    turn.output = outputOf?.call(result);
    return result;
  } catch (e) {
    turn.error = e.toString();
    rethrow;
  } finally {
    turn.end = DateTime.now();
    for (final observer in observers) {
      try {
        await observer(turn);
      } catch (e) {
        print("Error in AI observer: " + e.toString());
      }
    }
  }
}

// JSON text for any value: strings that already are JSON stay as they are.
String aiJsonText(Object? value) {
  if (value is String) {
    try {
      jsonDecode(value);
      return value;
    } catch (_) {
      return jsonEncode(value);
    }
  }
  return jsonEncode(value, toEncodable: (o) => o.toString());
}
