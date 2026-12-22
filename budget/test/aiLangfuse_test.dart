import 'dart:convert';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiLangfuse.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _config = LangfuseConfig(
    host: "https://lf.example.test/",
    publicKey: "pk-lf-1",
    secretKey: "sk-lf-2");

Map<String, String> _attrs(Map<String, dynamic> span) => {
      for (final a in span["attributes"])
        a["key"]:
            (a["value"]["stringValue"] ?? jsonEncode(a["value"])).toString()
    };

AiTurn _turn() {
  final t = AiTurn(
      feature: "chat",
      input: "How much did I spend?",
      sessionId: "session-1",
      secrets: ["sk-model-key-123"]);
  final s = t.start; // observations always happen after the turn starts
  t.add(AiObservation(
      type: AiObservationType.generation,
      name: "chat model",
      start: s,
      end: s.add(Duration(seconds: 2)),
      model: "qwen3.8-27b",
      input: [
        {
          "role": "user",
          "content": "How much did I spend? key sk-model-key-123"
        }
      ],
      output: {
        "role": "assistant",
        "content": "calling"
      },
      usage: {
        "input": 100,
        "output": 20,
        "total": 120
      }));
  t.add(AiObservation(
      type: AiObservationType.tool,
      name: "spending_summary",
      start: s.add(Duration(seconds: 2)),
      end: s.add(Duration(seconds: 3)),
      input: {"period": "this_month"},
      output: jsonEncode({"spent": 70})));
  t.output = "You spent 70.";
  t.end = s.add(Duration(seconds: 5));
  return t;
}

void main() {
  group("payload", () {
    test("one root span with a generation and a tool span under it", () {
      final turn = _turn();
      final body = buildLangfusePayload(turn);
      final spans = body["resourceSpans"][0]["scopeSpans"][0]["spans"] as List;
      expect(spans.length, 3);

      final root = spans[0];
      expect(root["traceId"], matches(RegExp(r"^[0-9a-f]{32}$")));
      expect(root["spanId"], turn.rootSpanId);
      expect(root.containsKey("parentSpanId"), false);
      final rootAttrs = _attrs(root);
      expect(rootAttrs["langfuse.trace.name"], "pecan-chat");
      expect(rootAttrs["langfuse.observation.type"], "agent");
      expect(rootAttrs["langfuse.session.id"], "session-1");
      expect(rootAttrs["langfuse.observation.input"],
          jsonEncode("How much did I spend?"));
      expect(rootAttrs["langfuse.observation.output"],
          jsonEncode("You spent 70."));

      final generation = spans[1], tool = spans[2];
      for (final child in [generation, tool]) {
        expect(child["traceId"], root["traceId"]);
        expect(child["parentSpanId"], root["spanId"]);
        expect(child["spanId"], matches(RegExp(r"^[0-9a-f]{16}$")));
      }
      expect({root["spanId"], generation["spanId"], tool["spanId"]}.length, 3);

      final g = _attrs(generation);
      expect(g["langfuse.observation.type"], "generation");
      expect(g["langfuse.observation.model.name"], "qwen3.8-27b");
      expect(g["gen_ai.request.model"], "qwen3.8-27b");
      expect(jsonDecode(g["langfuse.observation.usage_details"]!),
          {"input": 100, "output": 20, "total": 120});

      final t = _attrs(tool);
      expect(t["langfuse.observation.type"], "tool");
      expect(jsonDecode(t["langfuse.observation.input"]!),
          {"period": "this_month"});
      // a result that already is JSON is not double-encoded
      expect(jsonDecode(t["langfuse.observation.output"]!), {"spent": 70});
    });

    test("times are nanosecond strings and children sit inside the root", () {
      final spans = buildLangfusePayload(_turn())["resourceSpans"][0]
          ["scopeSpans"][0]["spans"] as List;
      BigInt n(String key, Map s) => BigInt.parse(s[key]);
      for (final s in spans) {
        expect(s["startTimeUnixNano"], isA<String>());
        expect(n("endTimeUnixNano", s) >= n("startTimeUnixNano", s), true);
      }
      expect(
          n("startTimeUnixNano", spans[1]) >= n("startTimeUnixNano", spans[0]),
          true);
    });

    test("the model api key is redacted from everything", () {
      final text = jsonEncode(buildLangfusePayload(_turn()));
      expect(text.contains("sk-model-key-123"), false);
      expect(text.contains("[redacted]"), true);
    });

    test("an error marks the span and the root", () {
      final turn = _turn()..error = "ai-timeout: slow";
      final spans = buildLangfusePayload(turn)["resourceSpans"][0]["scopeSpans"]
          [0]["spans"] as List;
      expect(spans[0]["status"]["code"], 2);
      expect(_attrs(spans[0])["langfuse.observation.level"], "ERROR");
      expect(spans[1]["status"]["code"], 1);
    });
  });

  group("request", () {
    test("endpoint tolerates a trailing slash", () {
      expect(langfuseEndpoint(_config).toString(),
          "https://lf.example.test/api/public/otel/v1/traces");
    });

    test("Basic auth with public:secret when there is no project id", () {
      final h = langfuseHeaders(_config);
      expect(h["Authorization"],
          "Basic ${base64Encode(utf8.encode("pk-lf-1:sk-lf-2"))}");
      expect(h["x-langfuse-ingestion-version"], "4");
      expect(h.containsKey("langfuse-project-id"), false);
    });

    test("Bearer secret plus project id when a project id is set", () {
      final h = langfuseHeaders(const LangfuseConfig(
          host: "https://x",
          publicKey: "",
          secretKey: "sk-lf-2",
          projectId: "proj-9"));
      expect(h["Authorization"], "Bearer sk-lf-2");
      expect(h["langfuse-project-id"], "proj-9");
    });

    test(
        "a config is complete with a secret and either a public key or a project id",
        () {
      expect(_config.isComplete, true);
      expect(
          const LangfuseConfig(host: "", publicKey: "p", secretKey: "s")
              .isComplete,
          false);
      expect(
          const LangfuseConfig(host: "h", publicKey: "", secretKey: "s")
              .isComplete,
          false);
      expect(
          const LangfuseConfig(
                  host: "h", publicKey: "", secretKey: "s", projectId: "x")
              .isComplete,
          true);
    });

    test("export posts the JSON body to the endpoint", () async {
      late http.Request seen;
      final client = MockClient((r) async {
        seen = r;
        return http.Response("{}", 200);
      });
      await exportToLangfuse(_turn(), _config, client: client);
      expect(seen.method, "POST");
      expect(seen.url.path, "/api/public/otel/v1/traces");
      expect(seen.headers["Content-Type"], contains("application/json"));
      expect(jsonDecode(seen.body)["resourceSpans"], isNotEmpty);
    });

    test("a rejected export says why, and the observer swallows it", () async {
      final client = MockClient((r) async => http.Response("nope", 401));
      await expectLater(
        exportToLangfuse(_turn(), _config, client: client),
        throwsA(isA<AiException>()
            .having((e) => e.key, "key", "ai-tracing-error")
            .having((e) => e.detail, "detail", contains("401"))),
      );
      await langfuseObserver(_config, client: client)(
          _turn()); // must not throw
    });

    test("ping sends a tiny trace", () async {
      int calls = 0;
      final client = MockClient((r) async {
        calls++;
        return http.Response("{}", 200);
      });
      await pingLangfuse(_config, client: client);
      expect(calls, 1);
    });
  });

  group("turns", () {
    test("model and tool calls reach the running turn through the zone",
        () async {
      final turn = AiTurn(feature: "chat", input: "q");
      final seen = <String>[];
      turn.onObservation = (o) => seen.add(o.name);
      await observeAiTurn(turn, () async {
        expect(AiTurn.current, same(turn));
        AiTurn.current!.add(AiObservation(
            type: AiObservationType.tool,
            name: "t",
            start: DateTime.now(),
            end: DateTime.now()));
        return "answer";
      }, observers: [], outputOf: (r) => r);
      expect(AiTurn.current, isNull);
      expect(seen, ["t"]);
      expect(turn.output, "answer");
      expect(turn.end, isNotNull);
    });

    test(
        "observers run after success and after failure; one that throws is ignored",
        () async {
      final finished = <String?>[];
      Future<void> good(AiTurn t) async => finished.add(t.error);
      Future<void> bad(AiTurn t) async => throw "observer broke";

      await observeAiTurn(AiTurn(feature: "chat", input: "q"), () async => 1,
          observers: [bad, good]);
      await expectLater(
        observeAiTurn(
            AiTurn(feature: "chat", input: "q"), () async => throw "boom",
            observers: [good]),
        throwsA("boom"),
      );
      expect(finished, [null, "boom"]);
    });

    test("secrets are redacted but short ones are left alone", () {
      final t = AiTurn(feature: "x", input: "y", secrets: ["abcd1234", "ab"]);
      expect(t.redact("key abcd1234 and ab"), "key [redacted] and ab");
    });

    test("aiJsonText keeps JSON strings and encodes the rest", () {
      expect(aiJsonText('{"a":1}'), '{"a":1}');
      expect(aiJsonText("plain words"), '"plain words"');
      expect(aiJsonText({"a": 1}), '{"a":1}');
      expect(aiJsonText(null), "null");
    });
  });
}
