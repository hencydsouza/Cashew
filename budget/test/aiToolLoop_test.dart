import 'dart:convert';
import 'package:budget/struct/aiClient.dart';
import 'package:budget/struct/aiToolLoop.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:flutter_test/flutter_test.dart';

AiReply _text(String content) => AiReply(
    content: content,
    toolCalls: const [],
    message: {"role": "assistant", "content": content},
    finishReason: "stop");

AiReply _calls(List<AiToolCall> calls) => AiReply(
    content: null,
    toolCalls: calls,
    message: {
      "role": "assistant",
      "content": null,
      "tool_calls": calls
          .map((c) => {
                "id": c.id,
                "type": "function",
                "function": {"name": c.name, "arguments": jsonEncode(c.arguments)}
              })
          .toList(),
    },
    finishReason: "tool_calls");

AiTool _tool(String name, Future<Object?> Function(Map<String, dynamic>) handler) =>
    AiTool(name: name, description: "", parameters: {"type": "object"}, handler: handler);

void main() {
  test("runs the requested tool, sends the result back, returns the final text", () async {
    final seen = <List<Map<String, dynamic>>>[];
    final loop = await aiRunWithTools(
      [aiUserMessage("what is 2+3?")],
      feature: "test",
      tools: [_tool("sum", (a) async => {"total": a["a"] + a["b"]})],
      send: (messages, {tools}) async {
        seen.add(List.of(messages));
        return seen.length == 1
            ? _calls([AiToolCall(id: "c1", name: "sum", arguments: {"a": 2, "b": 3})])
            : _text("It is 5");
      },
    );
    expect(loop.reply.content, "It is 5");
    expect(loop.toolCalls.single.name, "sum");
    // the second request carried the assistant tool-call message and the tool result
    final second = seen[1];
    expect(second[second.length - 1]["role"], "tool");
    expect(second[second.length - 1]["tool_call_id"], "c1");
    expect(second[second.length - 1]["content"], jsonEncode({"total": 5}));
    expect(loop.messages.last["content"], "It is 5");
  });

  test("a model that keeps asking for tools is stopped: the last round offers none", () async {
    int rounds = 0;
    bool lastHadTools = true;
    final loop = await aiRunWithTools(
      [aiUserMessage("loop")],
      feature: "test",
      maxRounds: 3,
      tools: [_tool("again", (a) async => "x")],
      send: (messages, {tools}) async {
        rounds++;
        lastHadTools = tools != null;
        return tools == null
            ? _text("giving up, here is what I have")
            : _calls([AiToolCall(id: "c$rounds", name: "again", arguments: {})]);
      },
    );
    expect(rounds, 4); // 3 tool rounds + the final answer
    expect(lastHadTools, false);
    expect(loop.reply.content, "giving up, here is what I have");
    expect(loop.toolCalls.length, 3);
  });

  test("an oversized tool result is replaced by an instruction to narrow the request", () async {
    List<Map<String, dynamic>>? secondRequest;
    int n = 0;
    await aiRunWithTools(
      [aiUserMessage("big")],
      feature: "test",
      maxToolResultChars: 50,
      tools: [_tool("big", (a) async => "y" * 500)],
      send: (messages, {tools}) async {
        n++;
        if (n == 1) return _calls([AiToolCall(id: "c1", name: "big", arguments: {})]);
        secondRequest = List.of(messages);
        return _text("ok");
      },
    );
    final content = secondRequest!.last["content"] as String;
    expect(content, contains("too large"));
    expect(content.length, lessThan(400));
  });

  test("tool calls are reported in order, and a tool error reaches the model, not the caller", () async {
    final order = <String>[];
    int n = 0;
    String? toolMessage;
    await aiRunWithTools(
      [aiUserMessage("go")],
      feature: "test",
      tools: [_tool("boom", (a) async => throw "nope")],
      onToolCall: (call) => order.add(call.name),
      send: (messages, {tools}) async {
        n++;
        if (n == 1) {
          return _calls([
            AiToolCall(id: "a", name: "boom", arguments: {}),
            AiToolCall(id: "b", name: "missing", arguments: {}),
          ]);
        }
        toolMessage = messages.where((m) => m["role"] == "tool").map((m) => m["content"]).join("|");
        return _text("done");
      },
    );
    expect(order, ["boom", "missing"]);
    expect(toolMessage, contains("nope"));
    expect(toolMessage, contains("Unknown tool"));
  });
}
