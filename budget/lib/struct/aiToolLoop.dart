import 'dart:convert';
import 'package:budget/struct/aiClient.dart';
import 'package:budget/struct/aiTools.dart';

// Provider-agnostic tool loop, shared by every AI consumer: ask the model, run the tools
// it requests, send the results back, repeat. It always ends with a text answer because
// the last round is sent without tools, so a model that keeps asking for more cannot loop
// forever or run up the bill.

// One model turn. Defaults to aiChat(); a consumer or a test can supply its own.
typedef AiSend = Future<AiReply> Function(
    List<Map<String, dynamic>> messages, {List<AiTool>? tools});

class AiToolLoopResult {
  final AiReply reply;
  // The full conversation including the assistant tool-call messages and tool results.
  // Feed it back in as `messages` for the next user turn.
  final List<Map<String, dynamic>> messages;
  final List<AiToolCall> toolCalls;
  const AiToolLoopResult({
    required this.reply,
    required this.messages,
    required this.toolCalls,
  });
}

String _tooLarge(String result, int limit) => jsonEncode({
      "error":
          "Tool result too large (${result.length} characters, limit $limit). Ask again with a narrower date range, fewer rows or a coarser grouping."
    });

Future<AiToolLoopResult> aiRunWithTools(
  List<Map<String, dynamic>> messages, {
  required String feature,
  required List<AiTool> tools,
  int maxRounds = 5,
  int maxToolResultChars = 12000,
  void Function(AiToolCall call)? onToolCall,
  AiSend? send,
}) async {
  final AiSend ask = send ??
      (m, {List<AiTool>? tools}) => aiChat(m, feature: feature, tools: tools);
  final registry = {for (final tool in tools) tool.name: tool};
  final transcript = List<Map<String, dynamic>>.from(messages);
  final made = <AiToolCall>[];

  for (int round = 0; round <= maxRounds; round++) {
    final lastRound = round == maxRounds;
    final reply = await ask(transcript, tools: lastRound ? null : tools);
    if (reply.toolCalls.isEmpty || lastRound) {
      transcript.add(reply.message);
      return AiToolLoopResult(
          reply: reply, messages: transcript, toolCalls: made);
    }
    transcript.add(reply.message);
    for (final call in reply.toolCalls) {
      made.add(call);
      onToolCall?.call(call);
      var result = await runAiToolCall(call, registry: registry);
      if (result.length > maxToolResultChars) {
        result = _tooLarge(result, maxToolResultChars);
      }
      transcript.add(aiToolResultMessage(call, result));
    }
  }
  throw StateError("unreachable: the last round always returns");
}
