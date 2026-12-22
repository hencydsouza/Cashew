import 'dart:convert';
import 'package:budget/struct/aiConfig.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

// A scripted OpenAI-compatible server: each request gets the next reply, and every request
// body is kept so tests can check exactly what the framework sent.
const testConfig = AiConfig(
    baseUrl: "https://example.test/v1",
    model: "test-model",
    apiKey: "sk-secret-123");

Map<String, dynamic> chatCompletion({
  String? content,
  List<Map<String, dynamic>> toolCalls = const [],
  Map<String, int>? usage,
}) =>
    {
      "id": "chatcmpl-1",
      "object": "chat.completion",
      "created": 1,
      "model": "test-model",
      "choices": [
        {
          "index": 0,
          "finish_reason": toolCalls.isEmpty ? "stop" : "tool_calls",
          "message": {
            "role": "assistant",
            "content": content,
            if (toolCalls.isNotEmpty) "tool_calls": toolCalls,
          }
        }
      ],
      "usage": usage ??
          {"prompt_tokens": 10, "completion_tokens": 5, "total_tokens": 15},
    };

Map<String, dynamic> toolCall(String id, String name,
        [Map<String, dynamic> args = const {}]) =>
    {
      "id": id,
      "type": "function",
      "function": {"name": name, "arguments": jsonEncode(args)},
    };

class ScriptedServer {
  ScriptedServer(this._replies);
  final List<http.Response Function(http.Request request)> _replies;
  final List<http.Request> requests = [];
  int get calls => requests.length;

  List<Map<String, dynamic>> bodies() =>
      requests.map((r) => jsonDecode(r.body) as Map<String, dynamic>).toList();

  // Convenience: every reply is a 200 with this JSON.
  static http.Response Function(http.Request) ok(Map<String, dynamic> json) =>
      (_) => http.Response(jsonEncode(json), 200,
          headers: {"content-type": "application/json"});

  static http.Response Function(http.Request) status(int code,
          [String body = "{}"]) =>
      (_) => http.Response(body, code,
          headers: {"content-type": "application/json"});

  late final MockClient client = MockClient((request) async {
    requests.add(request);
    final index = requests.length - 1;
    final reply =
        _replies[index < _replies.length ? index : _replies.length - 1];
    return reply(request);
  });
}
