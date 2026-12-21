import 'dart:convert';

// The tools the AI may call. Handlers must only READ data: the first version has no
// write tools (see the AI foundation design doc), and a consumer feature that needs
// one must go through its own design and confirmation step.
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

  Map<String, dynamic> toOpenAiSchema() => {
        "type": "function",
        "function": {
          "name": name,
          "description": description,
          "parameters": parameters,
        },
      };
}

class AiToolCall {
  final String id;
  final String name;
  final Map<String, dynamic> arguments;
  const AiToolCall(
      {required this.id, required this.name, required this.arguments});
}

final Map<String, AiTool> aiToolRegistry = {};

void registerAiTool(AiTool tool) {
  aiToolRegistry[tool.name] = tool;
}

// Runs one tool call and always returns a JSON string for the "tool" message,
// so a bad call or a handler error is reported to the model instead of crashing the chat.
Future<String> runAiToolCall(AiToolCall call, {Map<String, AiTool>? registry}) async {
  final tool = (registry ?? aiToolRegistry)[call.name];
  if (tool == null) {
    return jsonEncode({"error": "Unknown tool: ${call.name}"});
  }
  try {
    return jsonEncode(await tool.handler(call.arguments));
  } catch (e) {
    print("Error running AI tool ${call.name}: " + e.toString());
    return jsonEncode({"error": e.toString()});
  }
}
