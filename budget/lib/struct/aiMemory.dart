import 'dart:convert';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiTools.dart' show AI_NO_LOOKUP_TOOL;
import 'package:langchain/langchain.dart';
import 'package:langchain_core/memory.dart';

// The chat's memory for LangChain's agent executor. The framework's own window memory keeps
// only each question and the final answer, so a follow-up like "and how much did I receive?"
// has none of the data behind the last answer and a model will happily invent a number.
// This keeps the same window but saves each answer together with a compact note of what the
// tools returned for it, as plain text, so the history stays valid for every server.
final class PecanChatMemory extends BaseChatMemory {
  PecanChatMemory({required this.k, this.memoryKey = "history"})
      : super(
          chatHistory: ChatMessageHistory(),
          returnMessages: true,
          inputKey: "input",
          outputKey: "output",
        );

  final int k; // how many earlier question/answer pairs are remembered
  final String memoryKey;

  static const int _RESULT_LIMIT = 1500;
  static const int _NOTE_LIMIT = 4000;

  @override
  Set<String> get memoryKeys => {memoryKey};

  @override
  Future<MemoryVariables> loadMemoryVariables([
    final MemoryInputValues values = const {},
  ]) async {
    final all = k > 0 ? await chatHistory.getChatMessages() : <ChatMessage>[];
    return {
      memoryKey: all.length > k * 2 ? all.sublist(all.length - k * 2) : all
    };
  }

  @override
  Future<void> saveContext({
    required final MemoryInputValues inputValues,
    required final MemoryOutputValues outputValues,
  }) {
    final answer = outputValues["output"]?.toString() ?? "";
    final note = dataNote(AiTurn.current?.observations ?? const []);
    return super.saveContext(
      inputValues: inputValues,
      outputValues: {
        ...outputValues,
        "output": note.isEmpty ? answer : "$answer\n\n$note"
      },
    );
  }

  // "[Looked up: spending_summary(period: this_month) → {...}; ...]". It is for the model's
  // reference in later questions, so it is plain, bounded, and says it is not to be repeated.
  static String dataNote(List<AiObservation> observations) {
    final calls = observations.where((o) =>
        o.type == AiObservationType.tool &&
        o.error == null &&
        o.name != AI_NO_LOOKUP_TOOL);
    if (calls.isEmpty) return "";
    String clip(String text, int limit) =>
        text.length <= limit ? text : text.substring(0, limit) + "…";
    final parts = [
      for (final call in calls)
        "${call.name}(${call.input is Map ? (call.input as Map).entries.map((e) => "${e.key}: ${e.value}").join(", ") : ""}) → ${clip(call.output is String ? call.output as String : jsonEncode(call.output), _RESULT_LIMIT)}"
    ];
    return clip(
        "[Looked up for the answer above (for your reference, do not repeat it): ${parts.join("; ")}]",
        _NOTE_LIMIT);
  }
}
