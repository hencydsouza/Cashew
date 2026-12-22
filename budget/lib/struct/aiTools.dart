import 'dart:convert';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:langchain_core/tools.dart';

// The AI tool catalog: every tool the AI may call, in one place. Chat offers the enabled
// ones; the AI settings show the whole list with a switch each (see aiToolsPage.dart).
// Tools must only READ data: the first version has no write tools (see the AI foundation
// design doc), and a feature that needs one must go through its own design and confirmation.
class AiTool {
  final String name;
  final String description;
  // JSON schema of the arguments object, e.g. {"type": "object", "properties": {...}}
  final Map<String, dynamic> parameters;
  // Returns something jsonEncode can serialise: computed, labelled values, not raw tables.
  final Future<Object?> Function(Map<String, dynamic> arguments) handler;

  const AiTool({
    required this.name,
    required this.description,
    required this.parameters,
    required this.handler,
  });

  // Translation keys: the short activity label shown in the chat ("Checked spending totals"),
  // and the plain name and one-line description shown in the tool catalog.
  String get labelKey => "ai-chat-tool-$name";
  String get titleKey => "ai-tool-title-$name";
  String get summaryKey => "ai-tool-summary-$name";

  Map<String, dynamic> toOpenAiSchema() => {
        "type": "function",
        "function": {
          "name": name,
          "description": description,
          "parameters": parameters,
        },
      };
}

final Map<String, AiTool> aiToolCatalog = {};

void registerAiTool(AiTool tool) {
  aiToolCatalog[tool.name] = tool;
}

// What chat offers the model: the catalog minus the tools the user switched off.
List<AiTool> enabledAiTools() =>
    aiToolCatalog.values.where((t) => aiToolEnabled(t.name)).toList();

const int AI_TOOL_RESULT_LIMIT = 12000;

// An internal tool, not in the catalog: the model must make a tool call as the first step of
// every question, and this is the explicit way to say "nothing to look up" (greetings, thanks,
// requests it cannot do). It keeps the model from answering amounts from imagination.
const String AI_NO_LOOKUP_TOOL = "no_lookup_needed";

final AiTool aiNoLookupTool = AiTool(
  name: AI_NO_LOOKUP_TOOL,
  description:
      "Call this ONLY when the user's message needs no data from their finances: a greeting, thanks, a question about what you can do, or a request you cannot carry out (such as changing data). Never call it for a question about amounts, transactions, budgets, accounts, bills, goals or loans.",
  parameters: {
    "type": "object",
    "properties": {
      "reason": {"type": "string", "description": "Why no lookup is needed."}
    },
  },
  handler: (arguments) async => {
    "ok": true,
    "instruction":
        "No lookup needed. Now reply to the user in plain words and do not state any amounts."
  },
);

String _tooLarge(int length, int limit) => jsonEncode({
      "error":
          "Tool result too large ($length characters, limit $limit). Ask again with a narrower date range, fewer rows or a coarser grouping."
    });

// The one way a tool runs. It always returns text for the model: a handler error or an
// oversized result is reported back to the model (so it can correct itself), never thrown
// into the chat. Each call is recorded on the running turn for the chat screen and tracing.
Future<String> runAiTool(
  AiTool tool,
  Map<String, dynamic> arguments, {
  int maxChars = AI_TOOL_RESULT_LIMIT,
}) async {
  final start = DateTime.now();
  String result;
  String? error;
  try {
    result = jsonEncode(await tool.handler(arguments));
    if (result.length > maxChars) {
      error = "result too large (${result.length} characters)";
      result = _tooLarge(result.length, maxChars);
    }
  } catch (e) {
    print("Error running AI tool ${tool.name}: " + e.toString());
    error = e.toString();
    result = jsonEncode({"error": error});
  }
  AiTurn.current?.add(AiObservation(
    type: AiObservationType.tool,
    name: tool.name,
    start: start,
    end: DateTime.now(),
    input: arguments,
    output: result,
    error: error,
  ));
  return result;
}

// The framework's view of a catalog entry.
Tool toLangChainTool(AiTool tool, {int maxChars = AI_TOOL_RESULT_LIMIT}) =>
    Tool.fromFunction<Map<String, dynamic>, String>(
      name: tool.name,
      description: tool.description,
      inputJsonSchema: tool.parameters,
      getInputFromJson: (json) => json,
      func: (arguments) => runAiTool(tool, arguments, maxChars: maxChars),
    );
