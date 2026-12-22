import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiObservers.dart';
import 'package:http/http.dart' as http;
import 'package:http/retry.dart';
import 'package:langchain_core/chat_models.dart';
import 'package:langchain_core/prompts.dart';
import 'package:langchain_openai/langchain_openai.dart';

// The chat model: LangChain.dart's ChatOpenAI pointed at any OpenAI-compatible server,
// plus the three things the app needs around it: the framework's own retry client, errors
// as translation keys, and a report of every model call to the turn that is running.

class _TimeoutClient extends http.BaseClient {
  _TimeoutClient(this._inner, this._timeout);
  final http.Client _inner;
  final Duration _timeout;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) =>
      _inner.send(request).timeout(_timeout);
  @override
  void close() => _inner.close();
}

// Retries rate limits, 5xx and network failures with a growing delay. A timeout is not
// retried: a slow server stays slow, and three timeouts in a row is minutes of waiting.
http.Client _resilientClient(
        http.Client inner, Duration timeout, Duration retryDelay) =>
    RetryClient(
      _TimeoutClient(inner, timeout),
      retries: 2,
      when: (response) =>
          response.statusCode == 429 || response.statusCode >= 500,
      whenError: (error, _) =>
          error is SocketException || error is http.ClientException,
      delay: (attempt) => retryDelay * (attempt + 1),
    );

String? _serverMessage(Object? body) {
  if (body is String) {
    try {
      final parsed = jsonDecode(body);
      if (parsed is Map && parsed["error"] is Map)
        return parsed["error"]["message"]?.toString();
      if (parsed is Map && parsed["error"] != null)
        return parsed["error"].toString();
    } catch (_) {}
    if (body.trim().isEmpty) return null;
    return body.length > 300 ? body.substring(0, 300) : body;
  }
  if (body is Map && body["error"] is Map)
    return body["error"]["message"]?.toString();
  return null;
}

// Any error from the framework or the network, as an AiException the screens can translate.
AiException aiExceptionFrom(Object error) {
  if (error is AiException) return error;
  if (error is TimeoutException) return AiException("ai-timeout");
  if (error is SocketException)
    return AiException("ai-network-error", error.message);
  if (error is http.ClientException)
    return AiException("ai-network-error", error.message);
  if (error is OpenAIClientException) {
    // openai_dart wraps a transport failure (timeout, no network) and keeps the original in body
    final inner = error.body;
    if (error.code == null && (inner is Exception || inner is Error)) {
      return aiExceptionFrom(inner as Object);
    }
    final status = error.code ?? 0;
    final detail = _serverMessage(error.body) ?? error.message;
    if (status == 401 || status == 403)
      return AiException("ai-unauthorized", detail);
    if (status == 429) return AiException("ai-rate-limited", detail);
    if (status >= 500) return AiException("ai-server-error", detail);
    if (status == 0) return AiException("ai-network-error", detail);
    return AiException("ai-request-error", detail);
  }
  return AiException("ai-bad-response", error.toString());
}

// A message as plain data, for the activity log and traces.
Map<String, dynamic> describeChatMessage(ChatMessage message) => {
      "role": switch (message) {
        SystemChatMessage() => "system",
        HumanChatMessage() => "user",
        AIChatMessage() => "assistant",
        ToolChatMessage() => "tool",
        _ => message.runtimeType.toString(),
      },
      "content": message.contentAsString,
      if (message is AIChatMessage && message.toolCalls.isNotEmpty)
        "tool_calls": [
          for (final call in message.toolCalls)
            {"id": call.id, "name": call.name, "arguments": call.arguments}
        ],
      if (message is ToolChatMessage) "tool_call_id": message.toolCallId,
    };

class PecanChatModel extends ChatOpenAI {
  PecanChatModel({
    required AiConfig config,
    http.Client? client,
    Duration timeout = const Duration(seconds: 60),
    Duration retryDelay = const Duration(seconds: 1),
    double? temperature,
    this.requireToolFirst = false,
  })  : _modelName = config.model.trim(),
        super(
          apiKey: config.apiKey.trim().isEmpty ? null : config.apiKey.trim(),
          baseUrl: config.normalizedBaseUrl,
          client:
              _resilientClient(client ?? http.Client(), timeout, retryDelay),
          defaultOptions: ChatOpenAIOptions(
            model: config.model.trim(),
            temperature: temperature,
            // The framework's tools agent cannot answer several tool calls from one model
            // turn (see aiAgent.dart), so ask for one at a time.
            parallelToolCalls: false,
          ),
        );

  final String _modelName;

  // When on, the first model call of a question (the one right after the user's message, before
  // any tool result) must be a tool call. A model that is free to answer will state amounts it
  // has not looked up.
  final bool requireToolFirst;

  @override
  Future<ChatResult> invoke(
    final PromptValue input, {
    final ChatOpenAIOptions? options,
  }) async {
    final start = DateTime.now();
    final messages = input.toChatMessages();
    final sent = messages.map(describeChatMessage).toList();
    final effective = options ?? defaultOptions;
    final firstStep = messages.isNotEmpty && messages.last is HumanChatMessage;
    final callOptions =
        requireToolFirst && firstStep && (effective.tools?.isNotEmpty ?? false)
            ? effective.copyWith(toolChoice: ChatToolChoice.required)
            : options;
    try {
      final result = await super.invoke(input, options: callOptions);
      final usage = result.usage;
      AiTurn.current?.add(AiObservation(
        type: AiObservationType.generation,
        name: "chat model",
        start: start,
        end: DateTime.now(),
        model: _modelName,
        input: sent,
        output: describeChatMessage(result.output),
        usage: {
          if (usage.promptTokens != null) "input": usage.promptTokens!,
          if (usage.responseTokens != null) "output": usage.responseTokens!,
          if (usage.totalTokens != null) "total": usage.totalTokens!,
        },
      ));
      return result;
    } catch (e) {
      final failure = aiExceptionFrom(e);
      AiTurn.current?.add(AiObservation(
        type: AiObservationType.generation,
        name: "chat model",
        start: start,
        end: DateTime.now(),
        model: _modelName,
        input: sent,
        error: failure.toString(),
      ));
      throw failure;
    }
  }
}

// Sends one short fixed message so the user can check the address, model and key.
Future<String> aiPing(
  AiConfig config, {
  http.Client? client,
  List<AiObserver>? observers,
}) async {
  if (!config.isComplete) throw AiException("ai-not-configured");
  final model = PecanChatModel(config: config, client: client, temperature: 0);
  final turn = AiTurn(feature: "test", input: "ping", secrets: [config.apiKey]);
  return observeAiTurn(
    turn,
    () async {
      final result = await model
          .invoke(PromptValue.string("Reply with the single word: ok"));
      return result.output.content;
    },
    observers: observers ?? await defaultAiObservers(),
    outputOf: (reply) => reply,
  );
}
