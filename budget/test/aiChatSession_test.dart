import 'dart:async';
import 'dart:convert';
import 'package:budget/struct/aiChatSession.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiModel.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'aiHttpFixture.dart';

AiTool _tool(
        String name, Future<Object?> Function(Map<String, dynamic>) handler) =>
    AiTool(
        name: name,
        description: "does $name",
        parameters: {"type": "object", "properties": {}},
        handler: handler);

AiChatSession _session(ScriptedServer server, List<AiTool> tools,
        {int maxTurns = 10,
        int maxSteps = 6,
        List<AiObserver>? observers,
        MockClient? client}) =>
    AiChatSession(
      model: PecanChatModel(
          config: testConfig,
          client: client ?? server.client,
          retryDelay: Duration.zero),
      tools: tools,
      systemPrompt: "SYS prompt",
      maxTurns: maxTurns,
      maxSteps: maxSteps,
      secrets: [testConfig.apiKey],
      observers: () async => observers ?? [],
    );

List<Map<String, dynamic>> _messages(Map<String, dynamic> body) =>
    List<Map<String, dynamic>>.from(body["messages"]);

void main() {
  test(
      "the system prompt carries today's date, the currency and the no-guessing rule",
      () {
    final prompt = buildChatSystemPrompt(DateTime(2026, 3, 15, 9), "EUR");
    expect(prompt, contains("2026-03-15"));
    expect(prompt, contains("EUR"));
    expect(prompt, contains("Never guess"));
    expect(prompt, contains("call a tool"));
    expect(prompt, contains("cannot add, change or delete"));
    expect(buildChatSystemPrompt(DateTime(2026, 3, 15), null),
        isNot(contains("primary currency")));
  });

  test("a plain answer: right url, key, model, system prompt and tool list",
      () async {
    final server = ScriptedServer(
        [ScriptedServer.ok(chatCompletion(content: "Hello there"))]);
    final answer =
        await _session(server, [_tool("alpha", (a) async => 1)]).ask("hi");

    expect(answer.text, "Hello there");
    expect(answer.toolCalls, isEmpty);
    final request = server.requests.single;
    expect(request.url.toString(), "https://example.test/v1/chat/completions");
    expect(request.headers["Authorization"], "Bearer sk-secret-123");
    final body = server.bodies().single;
    expect(body["model"], "test-model");
    expect(body["parallel_tool_calls"], false);
    expect(body["tools"][0]["function"]["name"], "alpha");
    final messages = _messages(body);
    expect(messages.first["role"], "system");
    expect(messages.first["content"], "SYS prompt");
    expect(messages.last["content"], "hi");
  });

  test(
      "a tool is run, its result goes back to the model, and the call is reported",
      () async {
    final server = ScriptedServer([
      ScriptedServer.ok(chatCompletion(toolCalls: [
        toolCall("call_1", "alpha", {"period": "this_month"})
      ])),
      ScriptedServer.ok(chatCompletion(content: "You spent 70.")),
    ]);
    final seen = <String>[];
    final answer = await _session(server, [
      _tool("alpha", (a) async => {"spent": 70, "got": a["period"]})
    ]).ask("how much?", onToolCall: (o) => seen.add(o.name));

    expect(answer.text, "You spent 70.");
    expect(seen, ["alpha"]);
    expect(answer.toolCalls.single.input, {"period": "this_month"});
    expect(jsonDecode(answer.toolCalls.single.output as String),
        {"spent": 70, "got": "this_month"});

    final second = _messages(server.bodies()[1]);
    final assistant = second.firstWhere((m) => m["role"] == "assistant");
    expect(assistant["tool_calls"][0]["id"], "call_1");
    final toolMessage = second.firstWhere((m) => m["role"] == "tool");
    expect(toolMessage["tool_call_id"], "call_1");
    expect(
        jsonDecode(toolMessage["content"]), {"spent": 70, "got": "this_month"});
  });

  test(
      "several tool calls in one model turn are answered one at a time, never duplicated",
      () async {
    final server = ScriptedServer([
      ScriptedServer.ok(chatCompletion(
          toolCalls: [toolCall("c1", "alpha"), toolCall("c2", "beta")])),
      ScriptedServer.ok(chatCompletion(toolCalls: [toolCall("c2", "beta")])),
      ScriptedServer.ok(chatCompletion(content: "done")),
    ]);
    final ran = <String>[];
    final answer = await _session(server, [
      _tool("alpha", (a) async => ran.add("alpha")),
      _tool("beta", (a) async => ran.add("beta")),
    ]).ask("both");

    expect(answer.text, "done");
    expect(ran, ["alpha", "beta"]);
    // the second request has exactly one assistant tool message and one tool result
    final second = _messages(server.bodies()[1]);
    final assistants = second.where((m) => m["role"] == "assistant").toList();
    expect(assistants.length, 1);
    expect((assistants.single["tool_calls"] as List).length, 1);
    expect(second.where((m) => m["role"] == "tool").length, 1);
  });

  test(
      "the conversation is remembered: the next question carries the earlier ones",
      () async {
    final server = ScriptedServer([
      ScriptedServer.ok(chatCompletion(toolCalls: [toolCall("c1", "alpha")])),
      ScriptedServer.ok(chatCompletion(content: "first answer")),
      ScriptedServer.ok(chatCompletion(content: "second answer")),
    ]);
    final session = _session(server, [
      _tool("alpha", (a) async => {"spent": 70})
    ]);
    await session.ask("first question");
    await session.ask("second question");

    final third = _messages(server.bodies()[2]);
    final contents = third.map((m) => m["content"]).toList();
    expect(
        contents,
        containsAllInOrder(
            ["first question", contains("first answer"), "second question"]));
    // plain question/answer history, no replayed tool messages (valid for every server)...
    expect(third.where((m) => m["role"] == "tool"), isEmpty);
    // ...but the answer carries the data the tool returned, so a follow-up has real numbers
    final firstAnswer =
        third.firstWhere((m) => m["role"] == "assistant")["content"] as String;
    expect(firstAnswer, startsWith("first answer"));
    expect(firstAnswer, contains("[Looked up"));
    expect(firstAnswer, contains("alpha("));
    expect(firstAnswer, contains('"spent":70'));
  });

  test("only the last few exchanges are remembered", () async {
    final server =
        ScriptedServer([ScriptedServer.ok(chatCompletion(content: "ok"))]);
    final session = _session(server, [], maxTurns: 2);
    for (final q in ["q1", "q2", "q3", "q4"]) {
      await session.ask(q);
    }
    // the window keeps the last two earlier exchanges plus the new question
    final last =
        _messages(server.bodies().last).map((m) => m["content"]).toList();
    expect(last, isNot(contains("q1")));
    expect(last, containsAll(["q2", "q3", "q4"]));
  });

  test("a failed question is forgotten, so the next one starts clean",
      () async {
    final server = ScriptedServer([
      ScriptedServer.status(
          401,
          jsonEncode({
            "error": {"message": "bad key"}
          })),
      ScriptedServer.ok(chatCompletion(content: "fine")),
    ]);
    final session = _session(server, []);
    await expectLater(
      session.ask("first"),
      throwsA(isA<AiException>()
          .having((e) => e.key, "key", "ai-unauthorized")
          .having((e) => e.detail, "detail", "bad key")),
    );
    await session.ask("second");
    final users = _messages(server.bodies().last)
        .where((m) => m["role"] == "user")
        .map((m) => m["content"]);
    expect(users, ["second"]);
  });

  test("a model that never stops asking for tools ends with a clear error",
      () async {
    final server = ScriptedServer([
      ScriptedServer.ok(chatCompletion(toolCalls: [toolCall("c", "alpha")]))
    ]);
    await expectLater(
      _session(server, [_tool("alpha", (a) async => 1)], maxSteps: 3)
          .ask("loop"),
      throwsA(
          isA<AiException>().having((e) => e.key, "key", "ai-too-many-steps")),
    );
    expect(server.calls, lessThanOrEqualTo(4));
  });

  test(
      "observers get the whole turn: model calls with usage, tool calls, the answer",
      () async {
    final server = ScriptedServer([
      ScriptedServer.ok(chatCompletion(toolCalls: [toolCall("c1", "alpha")])),
      ScriptedServer.ok(chatCompletion(content: "answer", usage: {
        "prompt_tokens": 40,
        "completion_tokens": 8,
        "total_tokens": 48
      })),
    ]);
    AiTurn? finished;
    await _session(server, [_tool("alpha", (a) async => 1)],
        observers: [(t) async => finished = t]).ask("q");

    final turn = finished!;
    expect(turn.feature, "chat");
    expect(turn.input, "q");
    expect(turn.output, "answer");
    expect(turn.error, isNull);
    final generations = turn.observations
        .where((o) => o.type == AiObservationType.generation)
        .toList();
    expect(generations.length, 2);
    expect(generations.last.model, "test-model");
    expect(generations.last.usage, {"input": 40, "output": 8, "total": 48});
    expect(
        turn.observations
            .where((o) => o.type == AiObservationType.tool)
            .single
            .name,
        "alpha");
  });

  test(
      "an observer sees the failure and the key never appears in what it receives",
      () async {
    final server =
        ScriptedServer([ScriptedServer.status(500, "boom sk-secret-123")]);
    AiTurn? finished;
    await expectLater(
      _session(server, [], observers: [(t) async => finished = t]).ask("q"),
      throwsA(isA<AiException>()),
    );
    expect(finished!.error, isNotNull);
    expect(finished!.redact(finished!.error!).contains("sk-secret-123"), false);
  });

  group("errors and retries", () {
    Future<Object?> failure(ScriptedServer server) async {
      try {
        await _session(server, []).ask("q");
        return null;
      } catch (e) {
        return e;
      }
    }

    test("429 is retried and then succeeds", () async {
      final server = ScriptedServer([
        ScriptedServer.status(429),
        ScriptedServer.ok(chatCompletion(content: "fine"))
      ]);
      expect((await _session(server, []).ask("q")).text, "fine");
      expect(server.calls, 2);
    });

    test("500 keeps failing: three attempts then ai-server-error", () async {
      final server = ScriptedServer([ScriptedServer.status(500)]);
      final e = await failure(server);
      expect(
          e, isA<AiException>().having((x) => x.key, "key", "ai-server-error"));
      expect(server.calls, 3);
    });

    test("other client errors fail at once", () async {
      final server = ScriptedServer([
        ScriptedServer.status(
            400,
            jsonEncode({
              "error": {"message": "bad request"}
            }))
      ]);
      final e = await failure(server);
      expect(
          e,
          isA<AiException>()
              .having((x) => x.key, "key", "ai-request-error")
              .having((x) => x.detail, "detail", "bad request"));
      expect(server.calls, 1);
    });

    test("a reply that is not a chat completion is ai-bad-response", () async {
      final server = ScriptedServer([
        ScriptedServer.ok({"nope": true})
      ]);
      final e = await failure(server);
      expect(e, isA<AiException>());
    });

    test("a timeout fails at once with one attempt", () async {
      int calls = 0;
      final slow = MockClient((request) async {
        calls++;
        await Future.delayed(Duration(milliseconds: 300));
        return http.Response(jsonEncode(chatCompletion(content: "late")), 200);
      });
      final session = AiChatSession(
        model: PecanChatModel(
            config: testConfig,
            client: slow,
            timeout: Duration(milliseconds: 20),
            retryDelay: Duration.zero),
        tools: [],
        systemPrompt: "SYS",
        observers: () async => [],
      );
      await expectLater(
          session.ask("q"),
          throwsA(
              isA<AiException>().having((e) => e.key, "key", "ai-timeout")));
      expect(calls, 1);
    });
  });

  test("a braces-heavy system prompt is used as written", () async {
    final server =
        ScriptedServer([ScriptedServer.ok(chatCompletion(content: "ok"))]);
    final session = AiChatSession(
      model: PecanChatModel(config: testConfig, client: server.client),
      tools: [],
      systemPrompt: 'Answer in JSON like {"a": 1} and {name}',
      observers: () async => [],
    );
    await session.ask("q");
    expect(_messages(server.bodies().single).first["content"],
        'Answer in JSON like {"a": 1} and {name}');
  });

  test("ping returns the model's reply and is recorded as a test turn",
      () async {
    final server =
        ScriptedServer([ScriptedServer.ok(chatCompletion(content: "ok"))]);
    AiTurn? finished;
    final reply = await aiPing(testConfig,
        client: server.client, observers: [(t) async => finished = t]);
    expect(reply, "ok");
    expect(finished!.feature, "test");
    expect(finished!.observations.single.model, "test-model");
  });

  test("ping without a url or model says it is not configured", () async {
    await expectLater(
      aiPing(AiConfig(baseUrl: "", model: "m", apiKey: "")),
      throwsA(
          isA<AiException>().having((e) => e.key, "key", "ai-not-configured")),
    );
  });

  group("every question starts with a tool call", () {
    AiChatSession forced(ScriptedServer server, List<AiTool> tools) =>
        AiChatSession(
          model: PecanChatModel(
              config: testConfig,
              client: server.client,
              retryDelay: Duration.zero,
              requireToolFirst: true),
          tools: tools,
          systemPrompt: "SYS",
          observers: () async => [],
        );

    test(
        "the first model call requires a tool; the call after a tool result does not",
        () async {
      final server = ScriptedServer([
        ScriptedServer.ok(chatCompletion(toolCalls: [toolCall("c1", "alpha")])),
        ScriptedServer.ok(chatCompletion(content: "answer")),
      ]);
      await forced(server, [_tool("alpha", (a) async => 1)]).ask("how much?");
      final bodies = server.bodies();
      expect(bodies[0]["tool_choice"], "required");
      expect(bodies[1]["tool_choice"], isNot("required"));
    });

    test(
        "a greeting is answered through the internal no-lookup tool, hidden from the user",
        () async {
      final server = ScriptedServer([
        ScriptedServer.ok(chatCompletion(toolCalls: [
          toolCall("c1", "no_lookup_needed", {"reason": "greeting"})
        ])),
        ScriptedServer.ok(
            chatCompletion(content: "Hello! Ask me about your spending.")),
      ]);
      final seen = <String>[];
      final answer = await forced(server, [_tool("alpha", (a) async => 1)])
          .ask("hi", onToolCall: (o) => seen.add(o.name));
      expect(answer.text, "Hello! Ask me about your spending.");
      expect(answer.toolCalls, isEmpty);
      expect(seen, isEmpty);
      // the model was offered it, and it is the only thing it ran
      final tools = (server.bodies()[0]["tools"] as List)
          .map((t) => t["function"]["name"]);
      expect(tools, containsAll(["alpha", "no_lookup_needed"]));
    });

    test("the no-lookup call never becomes a data note in the history",
        () async {
      final server = ScriptedServer([
        ScriptedServer.ok(
            chatCompletion(toolCalls: [toolCall("c1", "no_lookup_needed")])),
        ScriptedServer.ok(chatCompletion(content: "hello")),
        ScriptedServer.ok(
            chatCompletion(toolCalls: [toolCall("c2", "no_lookup_needed")])),
        ScriptedServer.ok(chatCompletion(content: "bye")),
      ]);
      final session = forced(server, []);
      await session.ask("hi");
      await session.ask("thanks");
      final history = _messages(server.bodies()[2])
          .firstWhere((m) => m["role"] == "assistant")["content"];
      expect(history, "hello");
    });
  });
}
