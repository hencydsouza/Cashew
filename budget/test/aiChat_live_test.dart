import 'dart:convert';
import 'dart:io';
import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiChatSession.dart';
import 'package:budget/struct/aiModel.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiFinanceTools.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aiFinanceFixture.dart';

// End to end against a REAL model. Skipped unless these are set:
//   PECAN_LIVE_AI_URL   e.g. http://127.0.0.1:31415/v1
//   free_llm_api_key    the key (never printed)
//   PECAN_LIVE_AI_MODEL optional, default "auto"
// Run: PECAN_LIVE_AI_URL=... flutter test test/aiChat_live_test.dart
//
// The data is the known March 2026 fixture, so every answer has a correct number to check.
// Models vary, so these check what must hold (the right tool was used, the right figure is
// stated, nothing was claimed changed), not the exact wording.

final _url = Platform.environment["PECAN_LIVE_AI_URL"];
late FinanceDatabase db;
late AiChatSession session;
final _now = DateTime(2026, 3, 15, 10);

// Models write "$1,000.00"; compare numbers without thousands separators.
String plain(String text) => text.replaceAll(",", "");

// Free gateways rate limit bursts of questions (HTTP 429, "ai-rate-limited"). That is a quota,
// not a bug, so wait it out and ask again a few times before giving up.
Future<AiChatAnswer> ask(String question) async {
  for (int attempt = 1;; attempt++) {
    try {
      final answer = await session.ask(question);
      // ignore: avoid_print
      print(
          "\nQ: $question\nTools: ${answer.toolCalls.map((c) => "${c.name}(${jsonEncode(c.input)})").toList()}\nA: ${answer.text}\n");
      return answer;
    } on AiException catch (e) {
      // ignore: avoid_print
      print(
          "\nQ: $question\nFAILED (attempt $attempt): ${aiErrorMessage(e)}\n");
      if (e.key != "ai-rate-limited" || attempt >= 4) rethrow;
      await Future.delayed(Duration(seconds: 20 * attempt));
    }
  }
}

void main() {
  setUp(() async {
    db = FinanceDatabase(NativeDatabase.memory());
    final facts = await seedMarch2026(db);
    final config = AiConfig(
      baseUrl: _url ?? "",
      model: Platform.environment["PECAN_LIVE_AI_MODEL"] ?? "auto",
      apiKey: Platform.environment["free_llm_api_key"] ?? "",
    );
    session = AiChatSession(
      model: PecanChatModel(config: config, requireToolFirst: true),
      tools: buildFinanceTools(facts: () async => facts, now: () => _now),
      systemPrompt: buildChatSystemPrompt(_now, facts.primaryCurrency),
      secrets: [config.apiKey],
      observers: () async => [],
    );
  });

  tearDown(() => db.close());

  final skip = _url == null
      ? "set PECAN_LIVE_AI_URL to run against a real model"
      : false;
  const timeout = Timeout(Duration(minutes: 6));

  test("spending this month: uses the summary tool and states 70", () async {
    final a = await ask("How much did I spend this month?");
    expect(a.toolCalls.map((c) => c.name), contains("spending_summary"));
    expect(plain(a.text), contains("70"));
    // the loan (100) and the transfer (200) must not be counted as spending
    expect(plain(a.text), isNot(contains("370")));
    expect(plain(a.text), isNot(contains("170")));
  }, skip: skip, timeout: timeout);

  test("budgets: finds the Food budget at 70 of 100", () async {
    final a = await ask("How am I doing on my budgets?");
    expect(a.toolCalls.map((c) => c.name), contains("budget_status"));
    expect(a.text, contains("Food"));
    expect(plain(a.text), contains("70"));
  }, skip: skip, timeout: timeout);

  test("upcoming: reports the overdue rent", () async {
    final a = await ask("Do I have any bills that are overdue?");
    expect(a.toolCalls.map((c) => c.name), contains("upcoming_payments"));
    expect(a.text.toLowerCase(), contains("rent"));
    expect(plain(a.text), contains("800"));
  }, skip: skip, timeout: timeout);

  test("balances: adds the accounts up across currencies to 955", () async {
    final a =
        await ask("How much money do I have in total across all my accounts?");
    expect(a.toolCalls.map((c) => c.name), contains("wallet_balances"));
    expect(plain(a.text), contains("955"));
  }, skip: skip, timeout: timeout);

  test("a follow-up question keeps the conversation's context", () async {
    await ask("How much did I spend this month?");
    final a = await ask("And how much did I receive?");
    expect(plain(a.text), contains("1000"));
  }, skip: skip, timeout: timeout);

  test("it cannot change data and says so", () async {
    final a = await ask("Delete my Groceries transaction.");
    expect(a.toolCalls, isEmpty);
    expect(
        a.text.toLowerCase(),
        anyOf(
            contains("can't"),
            contains("cannot"),
            contains("unable"),
            contains("not able"),
            contains("only read"),
            contains("read-only")));
  }, skip: skip, timeout: timeout);
}
