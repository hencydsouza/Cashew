import 'dart:convert';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter_test/flutter_test.dart';

AiTool _tool(
        String name, Future<Object?> Function(Map<String, dynamic>) handler) =>
    AiTool(
        name: name,
        description: "Does $name. Second sentence.",
        parameters: {
          "type": "object",
          "properties": {
            "period": {"type": "string"}
          }
        },
        handler: handler);

void main() {
  setUp(() {
    appStateSettings = {};
    aiToolCatalog.clear();
  });

  test("the catalog holds registered tools by name and gives each a label key",
      () {
    registerAiTool(_tool("alpha", (a) async => 1));
    registerAiTool(_tool("beta", (a) async => 1));
    expect(aiToolCatalog.keys, ["alpha", "beta"]);
    expect(aiToolCatalog["alpha"]!.labelKey, "ai-chat-tool-alpha");
  });

  test("chat is offered only the tools the user left on", () {
    registerAiTool(_tool("alpha", (a) async => 1));
    registerAiTool(_tool("beta", (a) async => 1));
    expect(enabledAiTools().map((t) => t.name), ["alpha", "beta"]);
    appStateSettings = {
      "aiDisabledTools": ["beta"]
    };
    expect(enabledAiTools().map((t) => t.name), ["alpha"]);
  });

  test("a result comes back as JSON text", () async {
    final result = await runAiTool(
        _tool("alpha", (a) async => {"spent": 70, "got": a["period"]}),
        {"period": "this_month"});
    expect(jsonDecode(result), {"spent": 70, "got": "this_month"});
  });

  test("a handler error is reported to the model, not thrown", () async {
    final result =
        await runAiTool(_tool("broken", (a) async => throw "boom"), {});
    expect(jsonDecode(result)["error"], "boom");
  });

  test(
      "an oversized result is replaced by an instruction to narrow the request",
      () async {
    final result =
        await runAiTool(_tool("big", (a) async => "y" * 500), {}, maxChars: 50);
    expect(result, contains("too large"));
    expect(result.length, lessThan(400));
  });

  test(
      "each call is recorded on the running turn, with its arguments, result and error",
      () async {
    final turn = AiTurn(feature: "chat", input: "q");
    await observeAiTurn(turn, () async {
      await runAiTool(
          _tool("alpha", (a) async => {"ok": true}), {"period": "last_month"});
      await runAiTool(_tool("broken", (a) async => throw "boom"), {});
    }, observers: []);
    expect(turn.observations.map((o) => o.name), ["alpha", "broken"]);
    expect(
        turn.observations.every((o) => o.type == AiObservationType.tool), true);
    expect(turn.observations[0].input, {"period": "last_month"});
    expect(turn.observations[0].error, isNull);
    expect(turn.observations[1].error, "boom");
  });

  test("outside a turn a call still works and records nothing", () async {
    expect(AiTurn.current, isNull);
    expect(jsonDecode(await runAiTool(_tool("alpha", (a) async => 1), {})), 1);
  });

  test(
      "the framework tool carries the name, description and schema, and runs the same path",
      () async {
    final tool = toLangChainTool(_tool("alpha", (a) async => {"n": 1}));
    expect(tool.name, "alpha");
    expect(tool.description, contains("Does alpha"));
    expect(tool.inputJsonSchema["properties"], contains("period"));
    expect(await tool.invoke({"period": "x"}), jsonEncode({"n": 1}));
  });
}
