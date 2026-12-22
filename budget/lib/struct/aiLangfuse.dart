import 'dart:async';
import 'dart:convert';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:http/http.dart' as http;

// Sends a finished AI turn to Langfuse as OpenTelemetry spans (OTLP over HTTP, JSON body).
// There is no Dart SDK for Langfuse, and the legacy /api/public/ingestion route is being
// replaced by OpenTelemetry, so this is the supported way in.
// Docs: https://langfuse.com/integrations/native/opentelemetry
//
// Shape of a trace: one root span for the question (type "agent"), and under it one span per
// model call (type "generation", with model and token usage) and per tool call (type "tool").

const String _SERVICE = "pecan";
const int _SPAN_KIND_INTERNAL = 1;
const int _STATUS_ERROR = 2;

Map<String, dynamic> _str(String key, String value) => {
      "key": key,
      "value": {"stringValue": value}
    };
Map<String, dynamic> _strings(String key, List<String> values) => {
      "key": key,
      "value": {
        "arrayValue": {
          "values": [
            for (final v in values) {"stringValue": v}
          ]
        }
      }
    };
String _nanos(DateTime t) => (t.microsecondsSinceEpoch * 1000).toString();

String _text(AiTurn turn, Object? value) => turn.redact(aiJsonText(value));

Map<String, dynamic> _span(
  AiTurn turn, {
  required String id,
  String? parent,
  required String name,
  required DateTime start,
  required DateTime end,
  required List<Map<String, dynamic>> attributes,
  String? error,
}) =>
    {
      "traceId": turn.traceId,
      "spanId": id,
      if (parent != null) "parentSpanId": parent,
      "name": name,
      "kind": _SPAN_KIND_INTERNAL,
      "startTimeUnixNano": _nanos(start),
      "endTimeUnixNano": _nanos(end),
      "attributes": attributes,
      "status": error == null
          ? {"code": 1}
          : {"code": _STATUS_ERROR, "message": turn.redact(error)},
    };

// The OTLP/JSON body for one turn. Pure, so it can be checked without a server.
Map<String, dynamic> buildLangfusePayload(
  AiTurn turn, {
  String environment = "production",
  String release = "",
}) {
  final end = turn.end ?? DateTime.now();
  final spans = <Map<String, dynamic>>[
    _span(
      turn,
      id: turn.rootSpanId,
      name: "Pecan ${turn.feature}",
      start: turn.start,
      end: end,
      error: turn.error,
      attributes: [
        _str("langfuse.trace.name", "pecan-${turn.feature}"),
        _str("langfuse.observation.type", "agent"),
        if (turn.sessionId != null)
          _str("langfuse.session.id", turn.sessionId!),
        _strings("langfuse.trace.tags", ["pecan", turn.feature]),
        _str("langfuse.environment", environment),
        if (release.isNotEmpty) _str("langfuse.release", release),
        _str("langfuse.observation.input", _text(turn, turn.input)),
        if (turn.output != null)
          _str("langfuse.observation.output", _text(turn, turn.output)),
        if (turn.error != null) _str("langfuse.observation.level", "ERROR"),
      ],
    ),
    for (final o in turn.observations)
      _span(
        turn,
        id: _childId(turn, o),
        parent: turn.rootSpanId,
        name: o.name,
        start: o.start,
        end: o.end,
        error: o.error,
        attributes: [
          _str("langfuse.observation.type",
              o.type == AiObservationType.generation ? "generation" : "tool"),
          _str("langfuse.observation.input", _text(turn, o.input)),
          if (o.output != null)
            _str("langfuse.observation.output", _text(turn, o.output)),
          if (o.model != null) ...[
            _str("langfuse.observation.model.name", o.model!),
            _str("gen_ai.request.model", o.model!),
          ],
          if (o.usage != null)
            _str("langfuse.observation.usage_details", jsonEncode(o.usage)),
          if (o.error != null) _str("langfuse.observation.level", "ERROR"),
        ],
      ),
  ];
  return {
    "resourceSpans": [
      {
        "resource": {
          "attributes": [_str("service.name", _SERVICE)]
        },
        "scopeSpans": [
          {
            "scope": {"name": "pecan.ai", "version": "1"},
            "spans": spans,
          }
        ],
      }
    ]
  };
}

// A stable id per observation within a turn (16 hex chars), derived from its position.
String _childId(AiTurn turn, AiObservation o) {
  final index = turn.observations.indexOf(o) + 1;
  final base = turn.rootSpanId.substring(0, 12); // 12 hex + 4 hex index
  return base + index.toRadixString(16).padLeft(4, "0");
}

Uri langfuseEndpoint(LangfuseConfig config) =>
    Uri.parse("${config.normalizedHost}/api/public/otel/v1/traces");

Map<String, String> langfuseHeaders(LangfuseConfig config) => {
      "Content-Type": "application/json",
      // makes the data show up in real time on Langfuse v4
      "x-langfuse-ingestion-version": "4",
      if (config.projectId.trim().isNotEmpty) ...{
        "Authorization": "Bearer ${config.secretKey.trim()}",
        "langfuse-project-id": config.projectId.trim(),
      } else
        "Authorization":
            "Basic ${base64Encode(utf8.encode("${config.publicKey.trim()}:${config.secretKey.trim()}"))}",
    };

Future<void> exportToLangfuse(
  AiTurn turn,
  LangfuseConfig config, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 15),
}) async {
  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  try {
    final response = await httpClient
        .post(langfuseEndpoint(config),
            headers: langfuseHeaders(config),
            body: jsonEncode(buildLangfusePayload(turn)))
        .timeout(timeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw AiException("ai-tracing-error",
          "HTTP ${response.statusCode} ${response.reasonPhrase ?? ""}".trim());
    }
  } on TimeoutException {
    throw AiException("ai-tracing-error", "timeout");
  } finally {
    if (ownClient) httpClient.close();
  }
}

// Sends one tiny trace so the user finds out right away whether the address and keys work.
Future<void> pingLangfuse(LangfuseConfig config, {http.Client? client}) {
  final turn = AiTurn(feature: "tracing-test", input: "Pecan tracing test");
  turn.output = "ok";
  turn.end = DateTime.now();
  return exportToLangfuse(turn, config, client: client);
}

// Tracing must never get in the way of the chat: failures are only printed.
AiObserver langfuseObserver(LangfuseConfig config, {http.Client? client}) =>
    (turn) async {
      try {
        await exportToLangfuse(turn, config, client: client);
      } catch (e) {
        print("Error sending trace to Langfuse: " + e.toString());
      }
    };
