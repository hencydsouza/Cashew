import 'package:budget/struct/aiClient.dart';
import 'package:budget/struct/aiToolLoop.dart';
import 'package:budget/struct/aiTools.dart';

// The logic of one chat conversation, with no UI. History lives only in memory: closing
// the chat discards it (the privacy default in the design doc).

String buildChatSystemPrompt(DateTime now, String? primaryCurrency) => [
      "You are the assistant inside Pecan, a personal budgeting app. You answer questions about the user's own money.",
      "Today is ${now.toIso8601String().substring(0, 10)}.",
      if (primaryCurrency != null && primaryCurrency.isNotEmpty)
        "The user's primary currency is $primaryCurrency.",
      "Rules:",
      "- Use the tools to get every number, date and transaction. Never guess or estimate figures.",
      "- You can only read data. You cannot add, change or delete anything; if asked to, say you cannot do that yet.",
      "- State the date range and currency your answer covers, and say so when a result was cut off.",
      "- Transfers between the user's own accounts, loans and balance adjustments are not spending or income.",
      "- Be brief and use plain language. Use a short list or table only when it helps.",
      "- If a question is not about the user's finances, answer briefly and do not invent personal data.",
    ].join("\n");

// Keeps the system message and the last `maxTurns` turns. A turn runs from a user message
// up to the next one, so an assistant tool call is never separated from its tool results.
List<Map<String, dynamic>> trimChatTranscript(
    List<Map<String, dynamic>> messages, {int maxTurns = 10}) {
  final system = messages.where((m) => m["role"] == "system").toList();
  final rest = messages.where((m) => m["role"] != "system").toList();
  final turnStarts = [
    for (int i = 0; i < rest.length; i++)
      if (rest[i]["role"] == "user") i
  ];
  if (turnStarts.length <= maxTurns) return [...system, ...rest];
  return [...system, ...rest.sublist(turnStarts[turnStarts.length - maxTurns])];
}

class AiChatAnswer {
  final String text;
  final List<String> toolNames;
  const AiChatAnswer(this.text, this.toolNames);
}

class AiChatSession {
  final List<AiTool> tools;
  final int maxTurns;
  final AiSend? send; // for tests; the app uses the real client
  List<Map<String, dynamic>> _messages;

  AiChatSession({
    required this.tools,
    required String systemPrompt,
    this.maxTurns = 10,
    this.send,
  }) : _messages = [aiSystemMessage(systemPrompt)];

  Future<AiChatAnswer> ask(String text,
      {void Function(String toolName)? onToolCall}) async {
    final before = _messages;
    try {
      final loop = await aiRunWithTools(
        trimChatTranscript([...before, aiUserMessage(text)], maxTurns: maxTurns),
        feature: "chat",
        tools: tools,
        onToolCall: (call) => onToolCall?.call(call.name),
        send: send,
      );
      _messages = loop.messages;
      return AiChatAnswer(
          loop.reply.content?.trim() ?? "", loop.toolCalls.map((c) => c.name).toList());
    } catch (e) {
      _messages = before; // a failed question leaves no half-finished turn behind
      rethrow;
    }
  }
}
