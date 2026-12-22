import 'dart:io';
import 'dart:convert';
import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiFinanceTools.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aiFinanceFixture.dart';

late FinanceDatabase db;
late Map<String, AiTool> tools;
// "Today" is mid-March 2026, so the default period (this month) is the seeded month.
final _today = DateTime(2026, 3, 15);

Future<Map<String, dynamic>> call(String name,
        [Map<String, dynamic> args = const {}]) async =>
    jsonDecode(await runAiTool(tools[name]!, args));

void main() {
  setUp(() async {
    db = FinanceDatabase(NativeDatabase.memory());
    final facts = await seedMarch2026(db);
    tools = {
      for (final t
          in buildFinanceTools(facts: () async => facts, now: () => _today))
        t.name: t
    };
  });

  tearDown(() => db.close());

  group("resolveFinanceRange", () {
    test("named periods", () {
      final now = DateTime(2026, 3, 15); // a Sunday
      expect(resolveFinanceRange({}, now),
          (start: DateTime(2026, 3, 1), end: DateTime(2026, 3, 31)));
      expect(resolveFinanceRange({"period": "last_month"}, now),
          (start: DateTime(2026, 2, 1), end: DateTime(2026, 2, 28)));
      expect(resolveFinanceRange({"period": "this_week"}, now),
          (start: DateTime(2026, 3, 9), end: DateTime(2026, 3, 15)));
      expect(resolveFinanceRange({"period": "last_week"}, now),
          (start: DateTime(2026, 3, 2), end: DateTime(2026, 3, 8)));
      expect(resolveFinanceRange({"period": "last_30_days"}, now),
          (start: DateTime(2026, 2, 14), end: DateTime(2026, 3, 15)));
      expect(resolveFinanceRange({"period": "last_year"}, now),
          (start: DateTime(2025, 1, 1), end: DateTime(2025, 12, 31)));
    });

    test("january looks back into the previous year", () {
      final now = DateTime(2026, 1, 10);
      expect(resolveFinanceRange({"period": "last_month"}, now),
          (start: DateTime(2025, 12, 1), end: DateTime(2025, 12, 31)));
    });

    test(
        "explicit dates win, 'to' defaults to today, bad input explains itself",
        () {
      final now = DateTime(2026, 3, 15);
      expect(
          resolveFinanceRange({
            "period": "last_month",
            "from": "2026-01-05",
            "to": "2026-01-20"
          }, now),
          (start: DateTime(2026, 1, 5), end: DateTime(2026, 1, 20)));
      expect(resolveFinanceRange({"from": "2026-03-01"}, now),
          (start: DateTime(2026, 3, 1), end: DateTime(2026, 3, 15)));
      expect(
          () => resolveFinanceRange(
              {"from": "2026-03-10", "to": "2026-03-01"}, now),
          throwsA(contains("'to'")));
      expect(() => resolveFinanceRange({"from": "yesterday"}, now),
          throwsA(contains("date")));
      expect(() => resolveFinanceRange({"period": "fortnight"}, now),
          throwsA(contains("this_month")));
    });
  });

  test(
      "spending_summary defaults to this month and carries the conventions note",
      () async {
    final r = await call("spending_summary");
    expect(r["from"], "2026-03-01");
    expect(r["to"], "2026-03-31");
    expect(r["spent"], 70);
    expect(r["received"], 1000);
    expect(r["net"], 930);
    expect(r["currency"], "USD");
    expect(
        r["not_counted_as_spending_or_earning"]["loans_lent_or_borrowed_net"],
        -100);
    expect(r["notes"], contains("NOT spending or income"));
  });

  test("spending_summary groups and filters", () async {
    final r = await call(
        "spending_summary", {"group_by": "category", "category": "Food"});
    expect(r["spent"], 70);
    expect(r["received"], 0);
    expect((r["groups"] as List).single["name"], "Food");
    final feb = await call("spending_summary", {"period": "last_month"});
    expect(feb["spent"], 30);
  });

  test("a bad argument comes back as an error the model can act on", () async {
    final r = await call("spending_summary", {"group_by": "colour"});
    expect(r["error"], contains("'group_by' must be one of"));
    expect(r["error"], contains("category"));
    final r2 = await call("list_transactions", {"min_amount": "lots"});
    expect(r2["error"], contains("'min_amount' must be a number"));
  });

  test("list_transactions sorts, caps and reports how many matched", () async {
    final r = await call("list_transactions",
        {"kind": "expense", "sort": "largest", "limit": 1});
    expect(r["total_matching"], 2);
    expect(r["returned"], 1);
    final rows = r["transactions"] as List;
    expect(rows.length, 1);
    expect(rows.single["title"], "Groceries"); // 50 beats 10 EUR (= 20)
    final all = await call("list_transactions");
    expect(all["total_matching"], 7);
    expect((all["transactions"] as List).first["kind"], isNotNull);
  });

  test("limit is clamped to a safe range", () async {
    final r = await call("list_transactions", {"limit": 100000});
    expect(r["returned"], 7);
    final zero = await call("list_transactions", {"limit": 0});
    expect(zero["returned"], 1);
  });

  test(
      "wallet_balances reports each account and the total in the primary currency",
      () async {
    final r = await call("wallet_balances");
    expect(r["total_in_primary_currency"], 955); // 615 + 90 EUR * 2 + 160
    final accounts = {for (final a in r["accounts"]) a["account"]: a};
    expect(accounts["Bank"]["balance"], 615);
    expect(accounts["Euro"]["balance_in_primary_currency"], 180);
  });

  test("every tool is described well enough to be offered to a model", () {
    expect(tools.keys, [
      "spending_summary",
      "list_transactions",
      "wallet_balances",
      "budget_status",
      "upcoming_payments",
      "goals_and_loans",
    ]);
    for (final tool in tools.values) {
      final schema = tool.toOpenAiSchema()["function"];
      expect(schema["description"].toString().length, greaterThan(40));
      expect(schema["parameters"]["type"], "object");
    }
  });

  test(
      "budget_status reports limit, used and what is left, and can be narrowed by name",
      () async {
    final r = await call("budget_status");
    expect(r["as_of"], "2026-03-15");
    final budgets = {for (final b in r["budgets"]) b["name"]: b};
    expect(budgets["Food budget"]["limit"], 100);
    expect(budgets["Food budget"]["used"], 70);
    expect(budgets["Food budget"]["remaining"], 30);
    expect(budgets["Food budget"]["over_budget"], false);
    expect(budgets.containsKey("Old budget"), false);

    final one = await call("budget_status", {"name": "pay"});
    expect((one["budgets"] as List).single["name"], "Paycheck target");
  });

  test(
      "upcoming_payments separates overdue from upcoming and says these have not happened",
      () async {
    final r = await call("upcoming_payments");
    expect(r["from"], "2026-03-15");
    expect(r["to"], "2026-04-14");
    expect(r["total_items"], 2);
    expect(r["total_to_pay"], 815);
    expect(r["total_to_receive"], 0);
    final items = r["items"] as List;
    expect(items.map((i) => i["title"]), ["Rent", "Streaming"]);
    expect(items[0]["overdue"], true);
    expect(items[1].containsKey("overdue"), false);
    expect(items[1]["repeats"], "every month");
    expect(r["notes"], contains("have NOT happened yet"));

    final far = await call("upcoming_payments", {"days": 100});
    expect(far["total_items"], 3);
  });

  test("goals_and_loans reports progress for goals and for loans", () async {
    final r = await call("goals_and_loans");
    final goal = (r["goals"] as List).single;
    expect(goal["name"], "Vacation");
    expect(goal["target"], 500);
    expect(goal["reached"], 120);
    expect(goal["percent_reached"], 24);
    final loan = (r["loans"] as List).single;
    expect(loan["name"], "Sam owes me");
    expect(loan["type"], contains("they are owed"));
    expect(loan["reached"], 40);
    expect(loan["remaining"], 60);
  });

  group("a filter never makes up a number for a side it removed", () {
    test("kind: expense reports spent only, not received or net", () async {
      final r = await call("spending_summary", {"kind": "expense"});
      expect(r["spent"], 70);
      expect(r.containsKey("received"), false);
      expect(r.containsKey("net"), false);
      expect(r["filters_applied"], {"kind": "expense"});
      expect(r["scope_note"], contains("unknown, not zero"));
    });

    test("kind: income reports received only", () async {
      final r = await call("spending_summary", {"kind": "income"});
      expect(r["received"], 1000);
      expect(r.containsKey("spent"), false);
      expect(r.containsKey("net"), false);
    });

    test("the same applies to each group", () async {
      final r = await call(
          "spending_summary", {"kind": "expense", "group_by": "category"});
      final food = (r["groups"] as List).single;
      expect(food["spent"], 70);
      expect(food.containsKey("received"), false);
      expect(food.containsKey("net"), false);
    });

    test("a category filter keeps both sides but says what it covers",
        () async {
      final r = await call("spending_summary", {"category": "Food"});
      expect(r["spent"], 70);
      expect(r["received"], 0);
      expect(r["net"], -70);
      expect(r["filters_applied"], {"category": "Food"});
      expect(r["scope_note"], isNotNull);
    });

    test("no filter: the whole picture and no scope note", () async {
      final r = await call("spending_summary");
      expect(r["spent"], 70);
      expect(r["received"], 1000);
      expect(r["net"], 930);
      expect(r.containsKey("filters_applied"), false);
      expect(r.containsKey("scope_note"), false);
    });
  });

  test(
      "every tool has its chat label, catalog title and catalog description in en.json",
      () {
    final strings = jsonDecode(
            File("assets/translations/generated/en.json").readAsStringSync())
        as Map;
    for (final tool in tools.values) {
      for (final key in [tool.labelKey, tool.titleKey, tool.summaryKey]) {
        expect(strings.containsKey(key), true, reason: "missing string $key");
      }
    }
  });
}
