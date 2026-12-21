import 'dart:convert';
import 'package:budget/struct/aiClient.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiLog.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _config = AiConfig(
    baseUrl: "https://example.test/v1/", model: "test-model", apiKey: "sk-secret-123");

http.Response _json(Object body, [int status = 200]) => http.Response(
    jsonEncode(body), status,
    headers: {"content-type": "application/json"});

Map<String, dynamic> _reply(Map<String, dynamic> message) => {
      "choices": [
        {"message": message, "finish_reason": "stop"}
      ]
    };

void main() {
  test("plain reply is parsed, and the request has the right url, headers and body",
      () async {
    late http.Request seen;
    final client = MockClient((request) async {
      seen = request;
      return _json(_reply({"role": "assistant", "content": "ok"}));
    });
    final reply = await aiChat([aiUserMessage("hi")],
        feature: "test", config: _config, client: client);

    expect(reply.content, "ok");
    expect(reply.toolCalls, isEmpty);
    expect(seen.url.toString(), "https://example.test/v1/chat/completions");
    expect(seen.headers["Authorization"], "Bearer sk-secret-123");
    final body = jsonDecode(seen.body);
    expect(body["model"], "test-model");
    expect(body["messages"][0]["content"], "hi");
    expect(body.containsKey("tools"), false);
    expect(body.containsKey("stream"), false);
  });

  test("tools and json schema are sent, tool calls are parsed and run", () async {
    late Map<String, dynamic> body;
    final client = MockClient((request) async {
      body = jsonDecode(request.body);
      return _json(_reply({
        "role": "assistant",
        "content": null,
        "tool_calls": [
          {
            "id": "call_1",
            "type": "function",
            "function": {"name": "sum", "arguments": "{\"a\":2,\"b\":3}"}
          }
        ]
      }));
    });
    final sum = AiTool(
      name: "sum",
      description: "adds",
      parameters: {"type": "object"},
      handler: (args) async => {"total": args["a"] + args["b"]},
    );
    final reply = await aiChat([aiUserMessage("2+3?")],
        feature: "test",
        config: _config,
        client: client,
        tools: [sum],
        jsonSchema: {"type": "object"});

    expect(body["tools"][0]["function"]["name"], "sum");
    expect(body["response_format"]["type"], "json_schema");
    expect(reply.toolCalls.single.name, "sum");
    expect(reply.toolCalls.single.arguments, {"a": 2, "b": 3});
    expect(await runAiToolCall(reply.toolCalls.single, registry: {"sum": sum}),
        jsonEncode({"total": 5}));
  });

  test("an unknown tool or a throwing handler is reported back, not thrown", () async {
    final broken = AiTool(
        name: "broken",
        description: "",
        parameters: {},
        handler: (args) async => throw "boom");
    expect(
        await runAiToolCall(AiToolCall(id: "1", name: "nope", arguments: {}),
            registry: {}),
        contains("Unknown tool"));
    expect(
        await runAiToolCall(AiToolCall(id: "2", name: "broken", arguments: {}),
            registry: {"broken": broken}),
        contains("boom"));
  });

  test("401 fails at once with ai-unauthorized and the server's message", () async {
    int calls = 0;
    final client = MockClient((request) async {
      calls++;
      return _json({
        "error": {"message": "bad key"}
      }, 401);
    });
    await expectLater(
      aiChat([aiUserMessage("hi")],
          feature: "test", config: _config, client: client, retryDelay: Duration.zero),
      throwsA(isA<AiException>()
          .having((e) => e.key, "key", "ai-unauthorized")
          .having((e) => e.detail, "detail", "bad key")),
    );
    expect(calls, 1);
  });

  test("429 is retried and then succeeds", () async {
    int calls = 0;
    final client = MockClient((request) async {
      calls++;
      return calls == 1
          ? _json({}, 429)
          : _json(_reply({"role": "assistant", "content": "fine"}));
    });
    final reply = await aiChat([aiUserMessage("hi")],
        feature: "test", config: _config, client: client, retryDelay: Duration.zero);
    expect(reply.content, "fine");
    expect(calls, 2);
  });

  test("500 keeps failing: three attempts then ai-server-error", () async {
    int calls = 0;
    final client = MockClient((request) async {
      calls++;
      return _json({}, 500);
    });
    await expectLater(
      aiChat([aiUserMessage("hi")],
          feature: "test", config: _config, client: client, retryDelay: Duration.zero),
      throwsA(isA<AiException>().having((e) => e.key, "key", "ai-server-error")),
    );
    expect(calls, 3);
  });

  test("a reply that is not a chat completion is ai-bad-response", () async {
    final client = MockClient((request) async => _json({"nope": true}));
    await expectLater(
      aiChat([aiUserMessage("hi")], feature: "test", config: _config, client: client),
      throwsA(isA<AiException>().having((e) => e.key, "key", "ai-bad-response")),
    );
  });

  test("missing url or model is ai-not-configured and sends nothing", () async {
    int calls = 0;
    final client = MockClient((request) async {
      calls++;
      return _json({});
    });
    await expectLater(
      aiChat([aiUserMessage("hi")],
          feature: "test",
          config: const AiConfig(baseUrl: "", model: "m", apiKey: ""),
          client: client),
      throwsA(isA<AiException>().having((e) => e.key, "key", "ai-not-configured")),
    );
    expect(calls, 0);
  });

  test("streaming yields the text deltas in order", () async {
    final sse = [
      'data: {"choices":[{"delta":{"role":"assistant"}}]}',
      'data: {"choices":[{"delta":{"content":"Hel"}}]}',
      ': keep-alive',
      'data: {"choices":[{"delta":{"content":"lo"}}]}',
      'data: [DONE]',
    ].join("\n\n");
    late Map<String, dynamic> body;
    final client = MockClient.streaming((request, bodyStream) async {
      body = jsonDecode(await bodyStream.bytesToString());
      return http.StreamedResponse(Stream.value(utf8.encode(sse)), 200);
    });
    final chunks = await aiChatStream([aiUserMessage("hi")],
            feature: "test", config: _config, client: client)
        .toList();
    expect(chunks, ["Hel", "lo"]);
    expect(body["stream"], true);
  });

  test("the api key is redacted from anything that gets logged", () {
    expect(redactAiSecret("Bearer sk-secret-123 and sk-secret-123", "sk-secret-123"),
        "Bearer [redacted] and [redacted]");
    expect(redactAiSecret("unchanged", ""), "unchanged");
  });
}
