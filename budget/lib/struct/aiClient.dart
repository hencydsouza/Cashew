import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiLog.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;

// One OpenAI-compatible chat client (plain replies, JSON schema output, tool calling,
// streaming) for hosted or self-hosted endpoints. Both consumers (payment suggestions
// and chat) go through here.

// `key` is a translation key (shown with .tr() where the error is displayed),
// `detail` is the server's own message when there is one.
class AiException implements Exception {
  final String key;
  final String? detail;
  const AiException(this.key, [this.detail]);
  @override
  String toString() => detail == null ? key : "$key: $detail";
}

// Text to show the user for any error from this file.
String aiErrorMessage(Object error) => error is AiException
    ? error.key.tr() + (error.detail == null ? "" : "\n" + error.detail!)
    : error.toString();

class AiReply {
  final String? content;
  final List<AiToolCall> toolCalls;
  // The assistant message exactly as returned. Append it to `messages` before the
  // "tool" results when looping on tool calls.
  final Map<String, dynamic> message;
  final String? finishReason;
  const AiReply({
    required this.content,
    required this.toolCalls,
    required this.message,
    required this.finishReason,
  });
}

Map<String, dynamic> aiSystemMessage(String content) =>
    {"role": "system", "content": content};
Map<String, dynamic> aiUserMessage(String content) =>
    {"role": "user", "content": content};
Map<String, dynamic> aiToolResultMessage(AiToolCall call, String jsonResult) =>
    {"role": "tool", "tool_call_id": call.id, "content": jsonResult};

const int _AI_MAX_RETRIES = 2;

Future<AiConfig> _configFor(String feature, AiConfig? config) async {
  // A config passed in explicitly skips the settings switches (unit tests); app code never passes one.
  if (config == null && !aiFeatureAllowed(feature)) {
    throw AiException("ai-feature-disabled");
  }
  final resolved = config ?? await loadAiConfig();
  if (!resolved.isComplete) throw AiException("ai-not-configured");
  return resolved;
}

Map<String, String> _headers(AiConfig config) => {
      "Content-Type": "application/json",
      if (config.apiKey.trim().isNotEmpty)
        "Authorization": "Bearer ${config.apiKey.trim()}",
    };

Uri _chatUri(AiConfig config) {
  final uri = Uri.tryParse("${config.normalizedBaseUrl}/chat/completions");
  if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
    throw AiException("ai-not-configured");
  }
  return uri;
}

AiException _errorFromStatus(int status, String body) {
  String? detail;
  try {
    detail = jsonDecode(body)["error"]["message"]?.toString();
  } catch (_) {
    detail = body.trim().isEmpty
        ? null
        : (body.length > 300 ? body.substring(0, 300) : body);
  }
  if (status == 401 || status == 403) return AiException("ai-unauthorized", detail);
  if (status == 429) return AiException("ai-rate-limited", detail);
  if (status >= 500) return AiException("ai-server-error", detail);
  return AiException("ai-request-error", detail);
}

Map<String, dynamic> _requestBody(
  AiConfig config,
  List<Map<String, dynamic>> messages, {
  List<AiTool>? tools,
  Map<String, dynamic>? jsonSchema,
  double? temperature,
  bool stream = false,
}) =>
    {
      "model": config.model.trim(),
      "messages": messages,
      if (temperature != null) "temperature": temperature,
      if (tools != null && tools.isNotEmpty)
        "tools": tools.map((t) => t.toOpenAiSchema()).toList(),
      if (jsonSchema != null)
        "response_format": {
          "type": "json_schema",
          "json_schema": {"name": "result", "strict": true, "schema": jsonSchema},
        },
      if (stream) "stream": true,
    };

// Retries rate limits, 5xx and network failures with a growing delay. Other 4xx fail at once.
Future<http.Response> _post(
  http.Client client,
  AiConfig config,
  Map<String, dynamic> body,
  Duration timeout,
  Duration retryDelay,
) async {
  AiException? last;
  for (int attempt = 0; attempt <= _AI_MAX_RETRIES; attempt++) {
    if (attempt > 0) await Future.delayed(retryDelay * attempt);
    try {
      final response = await client
          .post(_chatUri(config),
              headers: _headers(config), body: jsonEncode(body))
          .timeout(timeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response;
      }
      final error =
          _errorFromStatus(response.statusCode, utf8.decode(response.bodyBytes));
      if (response.statusCode != 429 && response.statusCode < 500) throw error;
      last = error;
    } on TimeoutException {
      last = AiException("ai-timeout");
    } on SocketException catch (e) {
      last = AiException("ai-network-error", e.message);
    } on http.ClientException catch (e) {
      last = AiException("ai-network-error", e.message);
    }
  }
  throw last!;
}

AiReply _parseReply(http.Response response) {
  try {
    final choice = jsonDecode(utf8.decode(response.bodyBytes))["choices"][0];
    final message = Map<String, dynamic>.from(choice["message"]);
    final toolCalls = <AiToolCall>[];
    for (final call in (message["tool_calls"] as List? ?? [])) {
      Map<String, dynamic> arguments = {};
      try {
        arguments =
            Map<String, dynamic>.from(jsonDecode(call["function"]["arguments"]));
      } catch (e) {
        // The model sent malformed arguments: the handler gets none and reports it back.
        print("AI tool call had unreadable arguments: " + e.toString());
      }
      toolCalls.add(AiToolCall(
        id: call["id"].toString(),
        name: call["function"]["name"].toString(),
        arguments: arguments,
      ));
    }
    return AiReply(
      content: message["content"] as String?,
      toolCalls: toolCalls,
      message: message,
      finishReason: choice["finish_reason"] as String?,
    );
  } catch (e) {
    throw AiException("ai-bad-response", e.toString());
  }
}

String _describeReply(AiReply reply) => [
      if (reply.content != null) reply.content!,
      ...reply.toolCalls.map((c) => "tool call ${c.name}(${jsonEncode(c.arguments)})"),
    ].join("\n");

// One request, one reply. Pass `tools` to let the model ask for tool calls (see aiTools.dart);
// pass `jsonSchema` for structured output. `feature` is "suggestions", "chat" or "test".
Future<AiReply> aiChat(
  List<Map<String, dynamic>> messages, {
  required String feature,
  List<AiTool>? tools,
  Map<String, dynamic>? jsonSchema,
  double? temperature,
  AiConfig? config,
  http.Client? client,
  Duration timeout = const Duration(seconds: 60),
  Duration retryDelay = const Duration(seconds: 1),
}) async {
  final resolved = await _configFor(feature, config);
  final body = _requestBody(resolved, messages,
      tools: tools, jsonSchema: jsonSchema, temperature: temperature);
  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  final stopwatch = Stopwatch()..start();
  try {
    final reply =
        _parseReply(await _post(httpClient, resolved, body, timeout, retryDelay));
    await appendAiLog(
      feature: feature,
      model: resolved.model,
      request: jsonEncode(messages),
      response: _describeReply(reply),
      milliseconds: stopwatch.elapsedMilliseconds,
      secret: resolved.apiKey,
    );
    return reply;
  } catch (e) {
    await appendAiLog(
      feature: feature,
      model: resolved.model,
      request: jsonEncode(messages),
      error: e.toString(),
      milliseconds: stopwatch.elapsedMilliseconds,
      secret: resolved.apiKey,
    );
    rethrow;
  } finally {
    if (ownClient) httpClient.close();
  }
}

// Text replies only, as they arrive (server-sent events). Not retried once started.
// shortcut: streaming tool calls are not assembled, so use aiChat() when tools are needed.
Stream<String> aiChatStream(
  List<Map<String, dynamic>> messages, {
  required String feature,
  double? temperature,
  AiConfig? config,
  http.Client? client,
  Duration timeout = const Duration(seconds: 60),
}) async* {
  final resolved = await _configFor(feature, config);
  final request = http.Request("POST", _chatUri(resolved))
    ..headers.addAll(_headers(resolved))
    ..body = jsonEncode(
        _requestBody(resolved, messages, temperature: temperature, stream: true));
  final ownClient = client == null;
  final httpClient = client ?? http.Client();
  final stopwatch = Stopwatch()..start();
  final received = StringBuffer();
  String? error;
  try {
    http.StreamedResponse response;
    try {
      response = await httpClient.send(request).timeout(timeout);
    } on TimeoutException {
      throw AiException("ai-timeout");
    } on SocketException catch (e) {
      throw AiException("ai-network-error", e.message);
    } on http.ClientException catch (e) {
      throw AiException("ai-network-error", e.message);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw _errorFromStatus(
          response.statusCode, await response.stream.bytesToString());
    }
    await for (final line in response.stream
        .transform(utf8.decoder)
        .transform(const LineSplitter())) {
      if (!line.startsWith("data:")) continue;
      final data = line.substring(5).trim();
      if (data == "[DONE]") break;
      String? delta;
      try {
        delta = jsonDecode(data)["choices"][0]["delta"]["content"] as String?;
      } catch (_) {
        continue; // keep-alive or a chunk without text
      }
      if (delta == null || delta.isEmpty) continue;
      received.write(delta);
      yield delta;
    }
  } catch (e) {
    error = e.toString();
    rethrow;
  } finally {
    await appendAiLog(
      feature: feature,
      model: resolved.model,
      request: jsonEncode(messages),
      response: received.isEmpty ? null : received.toString(),
      error: error,
      milliseconds: stopwatch.elapsedMilliseconds,
      secret: resolved.apiKey,
    );
    if (ownClient) httpClient.close();
  }
}
