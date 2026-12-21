import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiFinance.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aiFinanceFixture.dart';

late FinanceDatabase db;
late FinanceFacts facts;
final _start = marchStart;
final _end = marchEnd;

void main() {
  setUp(() async {
    db = FinanceDatabase(NativeDatabase.memory());
    facts = await seedMarch2026(db);
  });

  tearDown(() => db.close());

  test(
      "only rows in the date range that have happened are returned, newest first",
      () async {
    final entries = await facts.entries(start: _start, end: _end);
    // not f1 (February), s1 (scheduled) or s2 (skipped)
    expect(entries.map((e) => e.id).toSet(),
        {"l1", "a1", "t1", "t2", "e2", "e1", "i1"});
    final dates = entries.map((e) => e.date).toList();
    expect(dates, [...dates]..sort((a, b) => b.compareTo(a)));
  });

  test("the last day of the range is included, whatever the time of day",
      () async {
    await insertTx(db, "late", "Late night", -1, DateTime(2026, 3, 31, 23, 30));
    final entries = await facts.entries(start: _start, end: _end);
    expect(entries.any((e) => e.id == "late"), true);
  });

  test("each row gets the right kind", () async {
    final entries = {
      for (final e
          in await facts.entries(start: _start, end: _end, includeUnpaid: true))
        e.id: e
    };
    expect(entries["e1"]!.kind, FinanceEntryKind.expense);
    expect(entries["i1"]!.kind, FinanceEntryKind.income);
    expect(entries["t1"]!.kind, FinanceEntryKind.transfer);
    expect(entries["t2"]!.kind, FinanceEntryKind.transfer);
    expect(entries["l1"]!.kind, FinanceEntryKind.loan);
    expect(entries["a1"]!.kind, FinanceEntryKind.adjustment);
    expect(entries["s1"]!.kind, FinanceEntryKind.scheduled);
    expect(
        entries.containsKey("s2"), false); // skipped items are never returned
  });

  test("amounts are signed and converted to the primary currency", () async {
    final e2 = (await facts.entries(start: _start, end: _end))
        .firstWhere((e) => e.id == "e2");
    expect(e2.amount, -10);
    expect(e2.currency, "EUR");
    expect(e2.amountPrimary, -20);
    expect(e2.category, "Food");
    expect(e2.subCategory, "Coffee");
    expect(e2.account, "Euro");
  });

  test(
      "summary counts spending and earning only; transfers, loans and corrections are separate",
      () async {
    final entries = await facts.entries(start: _start, end: _end);
    final s = summarizeFinance(entries,
        start: _start, end: _end, primaryCurrency: "USD");
    expect(s.spent, 70); // 50 + 10 EUR * 2
    expect(s.received, 1000);
    expect(s.transfersNet, 0); // -200 out, +100 EUR (= 200) in
    expect(s.loansNet, -100);
    expect(s.adjustmentsNet, -5);
    expect(s.count, 3);
    final json = s.toJson();
    expect(json["net"], 930);
    expect(json["currency"], "USD");
  });

  test("grouping by category sorts by size and keeps the totals consistent",
      () async {
    final entries = await facts.entries(start: _start, end: _end);
    final s = summarizeFinance(entries,
        start: _start,
        end: _end,
        primaryCurrency: "USD",
        groupBy: FinanceGroupBy.category);
    expect(s.groups.map((g) => g.name), ["Salary", "Food"]);
    final food = s.groups.firstWhere((g) => g.name == "Food");
    expect(food.spent, 70);
    expect(food.count, 2);
    expect(s.groups.fold<double>(0, (a, g) => a + g.spent), s.spent);
    expect(s.groups.fold<double>(0, (a, g) => a + g.received), s.received);
  });

  test("time groupings are in date order, and extra groups roll into one line",
      () async {
    final entries = await facts.entries(start: _start, end: _end);
    final byDay = summarizeFinance(entries,
        start: _start,
        end: _end,
        primaryCurrency: "USD",
        groupBy: FinanceGroupBy.day);
    expect(byDay.groups.map((g) => g.name),
        ["2026-03-01", "2026-03-05", "2026-03-06"]);
    final rolled = summarizeFinance(entries,
        start: _start,
        end: _end,
        primaryCurrency: "USD",
        groupBy: FinanceGroupBy.day,
        maxGroups: 1);
    expect(rolled.groups.length, 2);
    expect(rolled.groups.last.name, "(2 more)");
    expect(rolled.groups.fold<double>(0, (a, g) => a + g.spent), 70);
  });

  test(
      "filters match names case-insensitively; a category filter includes its sub-categories",
      () async {
    Future<List<String>> ids(FinanceFilter f) async =>
        (await facts.entries(start: _start, end: _end, filter: f))
            .map((e) => e.id)
            .toList();

    expect(
        await ids(FinanceFilter(category: "food")), containsAll(["e1", "e2"]));
    expect(await ids(FinanceFilter(category: "coffee")), ["e2"]);
    expect(
        await ids(FinanceFilter(account: "EURO")), containsAll(["e2", "t2"]));
    expect(await ids(FinanceFilter(search: "latte")), ["e2"]);
    expect(await ids(FinanceFilter(kind: FinanceEntryKind.income)), ["i1"]);
    expect(await ids(FinanceFilter(minAmount: 500)), ["i1"]);
    expect(
        await ids(FinanceFilter(maxAmount: 20, kind: FinanceEntryKind.expense)),
        ["e2"]); // 10 EUR = 20 USD
  });

  test(
      "balances add up every paid row per account, ignoring dates and scheduled items",
      () async {
    final balances = {for (final b in await facts.balances()) b.account: b};
    // Bank: -50 +1000 -200 -100 -5 -30 = 615 (the unpaid subscription is not counted)
    expect(balances["Bank"]!.balance, 615);
    // Euro: -10 +100 = 90 EUR = 180 USD
    expect(balances["Euro"]!.balance, 90);
    expect(balances["Euro"]!.balancePrimary, 180);
    // Savings: the 120 goal contribution + the 40 loan repayment
    expect(balances["Savings"]!.balance, 160);
  });

  test("entry JSON labels what a model needs and hides what it does not",
      () async {
    final json = (await facts.entries(start: _start, end: _end))
        .firstWhere((e) => e.id == "e2")
        .toJson();
    expect(json, {
      "date": "2026-03-06",
      "title": "Latte",
      "category": "Food",
      "subcategory": "Coffee",
      "account": "Euro",
      "currency": "EUR",
      "amount": -10,
      "amount_in_primary_currency": -20,
      "kind": "expense",
    });
  });

  group("scheduled items", () {
    final now = DateTime(2026, 3, 15, 10);

    test(
        "overdue and upcoming within the window, soonest first; skipped and far-off items left out",
        () async {
      final items = await facts.scheduled(now: now, days: 30);
      expect(items.map((e) => e.id), ["u1", "s1"]); // Rent (overdue), Streaming
      expect(
          items.every((e) => e.kind == FinanceEntryKind.scheduled && !e.paid),
          true);
    });

    test("a longer window reaches later items", () async {
      final items = await facts.scheduled(now: now, days: 100);
      expect(items.map((e) => e.id), ["u1", "s1", "u2"]);
    });

    test("subscriptions say how often they repeat", () async {
      final items = {
        for (final e in await facts.scheduled(now: now, days: 30)) e.id: e
      };
      expect(items["s1"]!.repeats, "every month");
      expect(items["s1"]!.toJson()["repeats"], "every month");
      expect(items["u1"]!.repeats, null);
    });
  });

  group("budgets", () {
    test(
        "each active budget is measured over its current period like the budget cards do",
        () async {
      final budgets = {
        for (final b in await facts.budgets(now: DateTime(2026, 3, 15)))
          b.name: b
      };
      expect(budgets.keys.toSet(),
          {"Food budget", "Paycheck target"}); // not the archived one

      final food = budgets["Food budget"]!;
      expect(food.start, DateTime(2026, 3, 1));
      expect(food.end, DateTime(2026, 3, 31));
      expect(food.limit, 100);
      expect(food.used,
          70); // 50 + 10 EUR * 2; the February purchase is outside the period
      expect(food.isIncomeBudget, false);
      expect(food.repeats, "every month");
      expect(food.daysLeft, 16);
      final json = food.toJson();
      expect(json["remaining"], 30);
      expect(json["percent_used"], 70);
      expect(json["over_budget"], false);

      final pay = budgets["Paycheck target"]!.toJson();
      expect(pay["type"], "income target");
      expect(pay["used"], 1000);
      expect(pay["target_reached"], true);
    });

    test("a period that is not the current one has no days left", () async {
      final later = await facts.budgets(now: DateTime(2026, 3, 15));
      expect(later.first.daysLeft, isNotNull);
    });
  });

  test("goals and loans use the app's progress rule", () async {
    final all = {for (final o in await facts.objectives()) o.name: o};
    final goal = all["Vacation"]!;
    expect(goal.isLoan, false);
    expect(goal.target, 500);
    expect(goal.reached, 120);
    expect(goal.percentage, closeTo(0.24, 1e-9));

    final loan = all["Sam owes me"]!;
    expect(loan.isLoan, true);
    expect(loan.lentByUser, true);
    expect(loan.target, 100);
    expect(loan.reached, 40);
    expect(loan.percentage, closeTo(0.4, 1e-9));
    expect(loan.toJson()["type"], contains("they are owed"));
    expect(loan.toJson()["remaining"], 60);
  });
}
