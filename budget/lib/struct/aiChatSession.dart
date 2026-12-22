import 'package:budget/database/tables.dart' show FinanceDatabase;
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiFinance.dart';
import 'package:budget/struct/aiFinanceTools.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/aiAgent.dart';
import 'package:budget/struct/aiMemory.dart';
import 'package:budget/struct/aiModel.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiObservers.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:langchain/langchain.dart';
import 'package:langchain_core/chat_models.dart';

// The logic of one chat conversation, with no UI: LangChain.dart's agent executor over the
// tool catalog, with the last few turns remembered. History lives only in memory: closing
// the chat discards it (the privacy default in the design doc).

String buildChatSystemPrompt(DateTime now, String? primaryCurrency) => [
      "You are the assistant inside Pecan, a personal budgeting app. You answer questions about the user's own money.",
      "Today is ${now.toIso8601String().substring(0, 10)}.",
      if (primaryCurrency != null && primaryCurrency.isNotEmpty)
        "The user's primary currency is $primaryCurrency.",
      "Rules:",
      "- Start every answer by calling a tool. Use a lookup tool for anything about the user's money. Call no_lookup_needed only for a greeting, thanks, a question about what you can do, or a request you cannot carry out. Then answer in words once you have the tool result.",
      "- Use the tools to get every number, date and transaction. Never guess or estimate figures.",
      "- Earlier answers in this conversation may end with a [Looked up: ...] note holding the data you fetched for them. You may use that data again, but never repeat the note in your reply. For any figure that is not in it or in an earlier answer, call a tool, even for a follow-up question. Never answer an amount from memory or general knowledge.",
      "- You can only read data. You cannot add, change or delete anything; if asked to, say you cannot do that yet.",
      "- State the date range and currency your answer covers, and say so when a result was cut off.",
      "- Transfers between the user's own accounts, loans and balance adjustments are not spending or income.",
      "- Be brief and use plain language. Use a short list or table only when it helps.",
      "- If a question is not about the user's finances, answer briefly and do not invent personal data.",
    ].join("\n");

class AiChatAnswer {
  final String text;
  // Every tool the AI called for this answer, with its arguments and result.
  final List<AiObservation> toolCalls;
  const AiChatAnswer(this.text, this.toolCalls);
}

const String _HISTORY_KEY = "history";

class AiChatSession {
  AiChatSession({
    required BaseChatModel model,
    required List<AiTool> tools,
    required String systemPrompt,
    this.maxTurns = 10,
    this.maxSteps = 6,
    this.secrets = const [],
    this.observers = defaultAiObservers,
  }) : _executor = AgentExecutor(
          agent: PecanToolsAgent.create(
            llm: model,
            tools: [
              for (final tool in [...tools, aiNoLookupTool])
                toLangChainTool(tool)
            ],
            systemPrompt: systemPrompt,
            historyKey: _HISTORY_KEY,
          ),
          maxIterations: maxSteps,
          memory: PecanChatMemory(k: maxTurns, memoryKey: _HISTORY_KEY),
        );

  final int maxTurns; // how many question/answer pairs are remembered
  final int maxSteps; // the most model/tool rounds one question may take
  final List<String> secrets; // redacted from logs and traces (the API key)
  final Future<List<AiObserver>> Function() observers;
  final AgentExecutor _executor;
  final String sessionId =
      DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  // A real data lookup, as opposed to the internal "no lookup needed" call.
  static bool _isLookup(AiObservation o) =>
      o.type == AiObservationType.tool && o.name != AI_NO_LOOKUP_TOOL;

  Future<AiChatAnswer> ask(
    String text, {
    void Function(AiObservation toolCall)? onToolCall,
  }) async {
    final turn = AiTurn(
        feature: "chat", input: text, sessionId: sessionId, secrets: secrets)
      ..onObservation = (o) {
        if (_isLookup(o)) onToolCall?.call(o);
      };
    return observeAiTurn<AiChatAnswer>(
      turn,
      () async {
        final Map<String, dynamic> result;
        try {
          result = await _executor.invoke({"input": text});
        } catch (e) {
          throw aiExceptionFrom(e);
        }
        final answer = (result["output"] as String? ?? "").trim();
        if (answer.startsWith("Agent stopped due to")) {
          throw AiException("ai-too-many-steps");
        }
        return AiChatAnswer(
            answer, turn.observations.where(_isLookup).toList());
      },
      observers: await observers(),
      outputOf: (answer) => answer.text,
    );
  }
}

// The app's wiring: the switches, the saved server settings, the finance tools the user has
// left on, and today's date and currency in the prompt. This is the one place that enforces
// the "chat" switch; the AiChatSession constructor stays free of settings so tests can build one.
Future<AiChatSession> createChatSession({FinanceDatabase? db}) async {
  if (!aiFeatureAllowed("chat")) throw AiException("ai-feature-disabled");
  final config = await loadAiConfig();
  if (!config.isComplete) throw AiException("ai-not-configured");
  registerFinanceTools();
  final facts = await FinanceFacts.load(db ?? database);
  return AiChatSession(
    model: PecanChatModel(config: config, requireToolFirst: true),
    tools: enabledAiTools(),
    systemPrompt: buildChatSystemPrompt(DateTime.now(), facts.primaryCurrency),
    secrets: [config.apiKey],
  );
}
