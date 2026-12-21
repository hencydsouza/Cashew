import 'package:budget/struct/aiChatSession.dart';
import 'package:budget/struct/aiClient.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:flutter_test/flutter_test.dart';

AiReply _text(String content) => AiReply(
    content: content,
    toolCalls: const [],
    message: {"role": "assistant", "content": content},
    finishReason: "stop");

AiReply _call(String name) => AiReply(
    content: null,
    toolCalls: [AiToolCall(id: "id-$name", name: name, arguments: const {})],
    message: {
      "role": "assistant",
      "content": null,
      "tool_calls": [
        {"id": "id-$name", "type": "function", "function": {"name": name, "arguments": "{}"}}
      ]
    },
    finishReason: "tool_calls");

Map<String, dynamic> _m(String role, [String content = "x"]) => {"role": role, "content": content};

void main() {
  test("the system prompt carries today's date, the currency and the no-guessing rule", () {
    final prompt = buildChatSystemPrompt(DateTime(2026, 3, 15, 9), "EUR");
    expect(prompt, contains("2026-03-15"));
    expect(prompt, contains("EUR"));
    expect(prompt, contains("Never guess"));
    expect(prompt, contains("cannot add, change or delete"));
    expect(buildChatSystemPrompt(DateTime(2026, 3, 15), null), isNot(contains("primary currency")));
  });

  group("trimChatTranscript", () {
    final messages = [
      _m("system"),
      _m("user", "q1"), _m("assistant", "a1"),
      _m("user", "q2"), _m("assistant", "calls"), _m("tool"), _m("assistant", "a2"),
      _m("user", "q3"), _m("assistant", "a3"),
    ];

    test("keeps everything when there are few enough turns", () {
      expect(trimChatTranscript(messages, maxTurns: 3), messages);
    });

    test("drops the oldest whole turns and keeps the system message", () {
      final trimmed = trimChatTranscript(messages, maxTurns: 2);
      expect(trimmed.map((m) => m["content"]).toList(),
          ["x", "q2", "calls", "x", "a2", "q3", "a3"]);
      expect(trimmed.first["role"], "system");
      // the tool message still follows the assistant message that asked for it
      final i = trimmed.indexWhere((m) => m["role"] == "tool");
      expect(trimmed[i - 1]["content"], "calls");
    });

    test("one turn keeps only the latest question and its answer", () {
      final trimmed = trimChatTranscript(messages, maxTurns: 1);
      expect(trimmed.map((m) => m["content"]).toList(), ["x", "q3", "a3"]);
    });
  });

  test("ask returns the answer, the tools used, and remembers the conversation", () async {
    final seen = <List<Map<String, dynamic>>>[];
    final used = <String>[];
    int n = 0;
    final session = AiChatSession(
      tools: [AiTool(name: "wallet_balances", description: "", parameters: {}, handler: (a) async => {"ok": true})],
      systemPrompt: "SYS",
      send: (messages, {tools}) async {
        seen.add(List.of(messages));
        n++;
        if (n == 1) return _call("wallet_balances");
        return _text("answer $n");
      },
    );
    final first = await session.ask("what do I have?", onToolCall: used.add);
    expect(first.text, "answer 2");
    expect(first.toolNames, ["wallet_balances"]);
    expect(used, ["wallet_balances"]);
    expect(seen.first.first["content"], "SYS");

    final second = await session.ask("and now?");
    expect(second.text, "answer 3");
    // the second request still contains the first question and its tool exchange
    final contents = seen.last.map((m) => m["content"]).toList();
    expect(contents, contains("what do I have?"));
    expect(seen.last.where((m) => m["role"] == "tool").length, 1);
    expect(seen.last.last["content"], "and now?");
  });

  test("a failed question is forgotten, so the next one starts clean", () async {
    bool fail = true;
    final seen = <List<Map<String, dynamic>>>[];
    final session = AiChatSession(
      tools: const [],
      systemPrompt: "SYS",
      send: (messages, {tools}) async {
        seen.add(List.of(messages));
        if (fail) throw const AiException("ai-timeout");
        return _text("fine");
      },
    );
    await expectLater(session.ask("first"), throwsA(isA<AiException>()));
    fail = false;
    await session.ask("second");
    expect(seen.last.where((m) => m["role"] == "user").map((m) => m["content"]), ["second"]);
  });
}
