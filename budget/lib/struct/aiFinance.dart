import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart' show getBudgetDate;
import 'package:budget/struct/currencyFunctions.dart';
import 'package:budget/struct/financeRules.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart';

// The one place that decides what a stored transaction MEANS. It knows nothing about AI:
// the AI tools, and any future consumer (reports, widgets), read money through here, so a
// sign, a transfer or a currency is interpreted exactly once.
//
// Conventions (the same rules the app's own totals use):
// - Only rows with `paid == true` have happened and count. Unpaid rows are scheduled items
//   (upcoming, subscriptions, repetitive); for credit/debt rows "paid" is inverted (true
//   while the loan is outstanding), so the same rule applies to them.
// - `amount` is signed: money in is positive, money out is negative.
// - Everything is also converted to the primary currency (`amountPrimary`) using the
//   app's own exchange logic, so rows from different accounts can be added up.

enum FinanceEntryKind {
  expense,
  income,
  // One leg of a move between two of the user's own accounts. Not spending, not earning.
  transfer,
  // A manual balance correction. Not spending, not earning.
  adjustment,
  // Money lent or borrowed (credit/debt). Not ordinary spending or earning.
  loan,
  // Not happened yet (upcoming, subscription, repetitive).
  scheduled,
}

double _money(double value) => (value * 100).roundToDouble() / 100;
String _day(DateTime date) => date.toIso8601String().substring(0, 10);

// "every month", "every 2 weeks". Custom periods have no fixed cycle, so no label.
String? _repeatsLabel(BudgetReoccurence? reoccurrence, int? periodLength) {
  final unit = switch (reoccurrence) {
    BudgetReoccurence.daily => "day",
    BudgetReoccurence.weekly => "week",
    BudgetReoccurence.monthly => "month",
    BudgetReoccurence.yearly => "year",
    BudgetReoccurence.custom || null => null,
  };
  if (unit == null) return null;
  final n = periodLength ?? 1;
  return n == 1 ? "every $unit" : "every $n ${unit}s";
}

class FinanceEntry {
  final String id;
  final DateTime date;
  final String title;
  final String note;
  final String category;
  final String? subCategory;
  final String account;
  final String? currency;
  final double amount;
  final double amountPrimary;
  final FinanceEntryKind kind;
  final bool paid;
  // For subscriptions and repeating payments, e.g. "every month".
  final String? repeats;

  const FinanceEntry({
    required this.id,
    required this.date,
    required this.title,
    required this.note,
    required this.category,
    required this.subCategory,
    required this.account,
    required this.currency,
    required this.amount,
    required this.amountPrimary,
    required this.kind,
    required this.paid,
    this.repeats,
  });

  Map<String, dynamic> toJson() => {
        "date": _day(date),
        "title": title,
        if (note.trim().isNotEmpty) "note": note.trim(),
        "category": category,
        if (subCategory != null) "subcategory": subCategory,
        "account": account,
        if (currency != null) "currency": currency,
        "amount": _money(amount),
        "amount_in_primary_currency": _money(amountPrimary),
        "kind": kind.name,
        if (!paid) "paid": false,
        if (repeats != null) "repeats": repeats,
      };
}

class FinanceFilter {
  // Names, matched case-insensitively. A category filter also matches its sub-categories.
  final String? category;
  final String? account;
  // Matches the title or the note.
  final String? search;
  final FinanceEntryKind? kind;
  // Absolute size in the primary currency.
  final double? minAmount;
  final double? maxAmount;

  const FinanceFilter(
      {this.category,
      this.account,
      this.search,
      this.kind,
      this.minAmount,
      this.maxAmount});

  bool get isEmpty =>
      category == null &&
      account == null &&
      search == null &&
      kind == null &&
      minAmount == null &&
      maxAmount == null;

  // The filters that are set, as the AI should see them.
  Map<String, dynamic> toJson() => {
        if (category != null) "category": category,
        if (account != null) "account": account,
        if (search != null) "search": search,
        if (kind != null) "kind": kind!.name,
        if (minAmount != null) "min_amount": minAmount,
        if (maxAmount != null) "max_amount": maxAmount,
      };

  bool matches(FinanceEntry e) {
    bool same(String? a, String? b) =>
        a != null &&
        b != null &&
        a.trim().toLowerCase() == b.trim().toLowerCase();
    if (category != null &&
        !same(e.category, category) &&
        !same(e.subCategory, category)) return false;
    if (account != null && !same(e.account, account)) return false;
    if (kind != null && e.kind != kind) return false;
    final size = e.amountPrimary.abs();
    if (minAmount != null && size < minAmount!) return false;
    if (maxAmount != null && size > maxAmount!) return false;
    if (search != null && search!.trim().isNotEmpty) {
      final q = search!.trim().toLowerCase();
      if (!e.title.toLowerCase().contains(q) &&
          !e.note.toLowerCase().contains(q)) {
        return false;
      }
    }
    return true;
  }
}

enum FinanceGroupBy { none, category, subcategory, account, day, week, month }

class FinanceGroup {
  final String name;
  final double spent;
  final double received;
  final int count;
  const FinanceGroup(this.name, this.spent, this.received, this.count);
  Map<String, dynamic> toJson(
          {bool showSpent = true,
          bool showReceived = true,
          bool showNet = true}) =>
      {
        "name": name,
        if (showSpent) "spent": _money(spent),
        if (showReceived) "received": _money(received),
        if (showNet) "net": _money(received - spent),
        "transactions": count,
      };
}

class FinanceSummary {
  final String? primaryCurrency;
  final DateTime start;
  final DateTime end;
  // Ordinary spending and earning only, as positive numbers in the primary currency.
  final double spent;
  final double received;
  // Reported separately so they are never mistaken for spending or earning.
  final double transfersNet;
  final double loansNet;
  final double adjustmentsNet;
  final int count;
  final List<FinanceGroup> groups;
  final FinanceFilter filter;

  const FinanceSummary({
    required this.primaryCurrency,
    required this.start,
    required this.end,
    required this.spent,
    required this.received,
    required this.transfersNet,
    required this.loansNet,
    required this.adjustmentsNet,
    required this.count,
    required this.groups,
    this.filter = const FinanceFilter(),
  });

  // A filter can take one side out of the totals (kind: expense leaves no income), and a
  // number for a side that was filtered out is not "0", it is unknown. So only the sides the
  // filter keeps are reported, and the filters are named so the totals are not mistaken for
  // the whole picture.
  bool get _showSpent =>
      filter.kind == null || filter.kind == FinanceEntryKind.expense;
  bool get _showReceived =>
      filter.kind == null || filter.kind == FinanceEntryKind.income;
  bool get _showNet => filter.kind == null;

  Map<String, dynamic> toJson() => {
        "from": _day(start),
        "to": _day(end),
        if (primaryCurrency != null) "currency": primaryCurrency,
        if (_showSpent) "spent": _money(spent),
        if (_showReceived) "received": _money(received),
        if (_showNet) "net": _money(received - spent),
        "transactions": count,
        if (!filter.isEmpty) ...{
          "filters_applied": filter.toJson(),
          "scope_note":
              "These totals cover only transactions matching filters_applied, not all spending and income. A figure that is not listed was filtered out and is unknown, not zero.",
        },
        "not_counted_as_spending_or_earning": {
          "transfers_between_own_accounts_net": _money(transfersNet),
          "loans_lent_or_borrowed_net": _money(loansNet),
          "balance_adjustments_net": _money(adjustmentsNet),
        },
        if (groups.isNotEmpty)
          "groups": groups
              .map((g) => g.toJson(
                  showSpent: _showSpent,
                  showReceived: _showReceived,
                  showNet: _showNet))
              .toList(),
      };
}

class FinanceBalance {
  final String account;
  final String? currency;
  final double balance;
  final double balancePrimary;
  const FinanceBalance(
      this.account, this.currency, this.balance, this.balancePrimary);
  Map<String, dynamic> toJson() => {
        "account": account,
        if (currency != null) "currency": currency,
        "balance": _money(balance),
        "balance_in_primary_currency": _money(balancePrimary),
      };
}

class FinanceBudget {
  final String name;
  final DateTime start;
  final DateTime end;
  // In the primary currency. An expense budget's `used` is money spent; an income
  // budget's is money received.
  final double limit;
  final double used;
  final bool isIncomeBudget;
  final String? repeats;
  final int? daysLeft; // null when this period is not the current one
  const FinanceBudget({
    required this.name,
    required this.start,
    required this.end,
    required this.limit,
    required this.used,
    required this.isIncomeBudget,
    required this.repeats,
    required this.daysLeft,
  });
  Map<String, dynamic> toJson() => {
        "name": name,
        "type": isIncomeBudget ? "income target" : "spending limit",
        "period_from": _day(start),
        "period_to": _day(end),
        if (repeats != null) "repeats": repeats,
        "limit": _money(limit),
        "used": _money(used),
        "remaining": _money(limit - used),
        "percent_used": limit == 0 ? null : (used / limit * 100).round(),
        isIncomeBudget ? "target_reached" : "over_budget":
            isIncomeBudget ? used >= limit : used > limit,
        if (daysLeft != null) "days_left_in_period": daysLeft,
      };
}

class FinanceObjective {
  final String name;
  final bool isLoan;
  // Loans only: true when someone owes the user (the user lent), false when the user owes.
  final bool? lentByUser;
  final double target;
  final double reached;
  final double percentage; // 0 to 1+
  final DateTime? endDate;
  final bool differenceOnly;
  const FinanceObjective({
    required this.name,
    required this.isLoan,
    required this.lentByUser,
    required this.target,
    required this.reached,
    required this.percentage,
    required this.endDate,
    required this.differenceOnly,
  });
  Map<String, dynamic> toJson() => {
        "name": name,
        "type": !isLoan
            ? "savings or spending goal"
            : (lentByUser == true
                ? "loan the user gave (they are owed)"
                : "loan the user took (they owe)"),
        if (!differenceOnly) "target": _money(target),
        "reached": _money(reached),
        if (!differenceOnly) "remaining": _money(target - reached),
        if (!differenceOnly) "percent_reached": (percentage * 100).round(),
        if (differenceOnly)
          "note": "open-ended loan that only tracks the running difference",
        if (endDate != null) "end_date": _day(endDate!),
      };
}

class FinanceFacts {
  final FinanceDatabase db;
  final List<TransactionWallet> wallets;
  final String? primaryCurrency;
  // Multiplier that turns an amount in this account's currency into the primary currency.
  final double Function(TransactionWallet wallet) toPrimary;

  FinanceFacts({
    required this.db,
    required this.wallets,
    required this.primaryCurrency,
    required this.toPrimary,
  });

  AllWallets get allWallets => AllWallets(
      list: wallets, indexedByPk: {for (final w in wallets) w.walletPk: w});

  // The app's real wiring: the user's accounts and the app's own currency conversion.
  static Future<FinanceFacts> load(FinanceDatabase db) async {
    final list = await db.getAllWallets();
    final all = AllWallets(
        list: list, indexedByPk: {for (final w in list) w.walletPk: w});
    return FinanceFacts(
      db: db,
      wallets: list,
      primaryCurrency:
          all.indexedByPk[appStateSettings["selectedWalletPk"]]?.currency,
      toPrimary: (wallet) => amountRatioToPrimaryCurrency(all, wallet.currency),
    );
  }

  static FinanceEntryKind _kindOf(Transaction t) {
    if (t.categoryFk == "0") return FinanceEntryKind.adjustment;
    if (t.type == TransactionSpecialType.credit ||
        t.type == TransactionSpecialType.debt) return FinanceEntryKind.loan;
    if (!t.paid) return FinanceEntryKind.scheduled;
    if (t.pairedTransactionFk != null) return FinanceEntryKind.transfer;
    return t.income ? FinanceEntryKind.income : FinanceEntryKind.expense;
  }

  static String? _repeatsOf(Transaction t) =>
      t.type == TransactionSpecialType.subscription ||
              t.type == TransactionSpecialType.repetitive
          ? _repeatsLabel(t.reoccurrence, t.periodLength)
          : null;

  Future<Map<String, TransactionCategory>> _categories() async {
    final list = await db.getAllCategories(
        allCategories: true, includeSubCategories: true);
    return {for (final c in list) c.categoryPk: c};
  }

  FinanceEntry _entry(
      Transaction t,
      Map<String, TransactionCategory> categories,
      Map<String, TransactionWallet> walletsByPk) {
    final wallet = walletsByPk[t.walletFk];
    final ratio = wallet == null ? 1.0 : toPrimary(wallet);
    return FinanceEntry(
      id: t.transactionPk,
      date: t.dateCreated,
      title: t.name,
      note: t.note,
      category: categories[t.categoryFk]?.name ?? "Unknown",
      subCategory:
          t.subCategoryFk == null ? null : categories[t.subCategoryFk]?.name,
      account: wallet?.name ?? "Unknown",
      currency: wallet?.currency?.toUpperCase(),
      amount: t.amount,
      amountPrimary: t.amount * ratio,
      kind: _kindOf(t),
      paid: t.paid,
      repeats: _repeatsOf(t),
    );
  }

  // Everything in the date range (whole days, both ends included), newest first.
  // By default only rows that have happened; `includeUnpaid` adds scheduled items
  // and settled loans. Skipped scheduled items are never returned.
  Future<List<FinanceEntry>> entries({
    required DateTime start,
    required DateTime end,
    FinanceFilter filter = const FinanceFilter(),
    bool includeUnpaid = false,
  }) async {
    final categories = await _categories();
    final walletsByPk = {for (final w in wallets) w.walletPk: w};
    final rows = await (db.select(db.transactions)
          ..where((t) => db.onlyShowBasedOnTimeRange(t, start, end, null))
          ..orderBy([(t) => OrderingTerm.desc(t.dateCreated)]))
        .get();
    return rows
        .where((t) => !t.skipPaid && (includeUnpaid || t.paid))
        .map((t) => _entry(t, categories, walletsByPk))
        .where(filter.matches)
        .toList();
  }

  // Scheduled items that have not happened yet: everything overdue plus what is due within
  // `days` days, soonest first. Skipped items are left out.
  Future<List<FinanceEntry>> scheduled(
      {required DateTime now, required int days}) async {
    final categories = await _categories();
    final walletsByPk = {for (final w in wallets) w.walletPk: w};
    final until =
        DateTime(now.year, now.month, now.day).add(Duration(days: days + 1));
    final rows = await (db.select(db.transactions)
          ..where((t) =>
              t.paid.equals(false) &
              t.skipPaid.equals(false) &
              t.type.isInValues([
                TransactionSpecialType.upcoming,
                TransactionSpecialType.subscription,
                TransactionSpecialType.repetitive,
              ]) &
              t.dateCreated.isSmallerThanValue(until))
          ..orderBy([(t) => OrderingTerm.asc(t.dateCreated)]))
        .get();
    return rows.map((t) => _entry(t, categories, walletsByPk)).toList();
  }

  // Every active budget for its current period, computed exactly as the budget cards do
  // (same period, same total, same sign rule).
  Future<List<FinanceBudget>> budgets({required DateTime now}) async {
    final all = allWallets;
    final today = DateTime(now.year, now.month, now.day);
    final result = <FinanceBudget>[];
    for (final b in await db.getAllBudgets()) {
      if (b.archived) continue;
      final range = getBudgetDate(b, now);
      final total = await db
          .watchTotalOfBudget(
            allWallets: all,
            start: range.start,
            end: range.end,
            categoryFks: b.categoryFks,
            categoryFksExclude: b.categoryFksExclude,
            budgetTransactionFilters: b.budgetTransactionFilters,
            memberTransactionFilters: b.memberTransactionFilters,
            onlyShowTransactionsBelongingToBudgetPk:
                b.sharedKey != null || b.addedTransactionsOnly == true
                    ? b.budgetPk
                    : null,
            budget: b,
          )
          .first;
      final current = !range.start.isAfter(today) && !range.end.isBefore(today);
      result.add(FinanceBudget(
        name: b.name,
        start: range.start,
        end: range.end,
        limit: budgetAmountToPrimaryCurrency(all, b),
        used: (total ?? 0) * determineBudgetPolarity(b),
        isIncomeBudget: b.income,
        repeats: _repeatsLabel(b.reoccurrence, b.periodLength),
        daysLeft: current ? range.end.difference(today).inDays : null,
      ));
    }
    return result;
  }

  // Savings goals and loans, with progress computed by the same rule the goal screens use.
  Future<List<FinanceObjective>> objectives() async {
    final all = allWallets;
    final result = <FinanceObjective>[];
    for (final type in ObjectiveType.values) {
      for (final o in await db.getAllObjectives(
          objectiveType: type, isArchived: false)) {
        final towards = await db.watchTotalTowardsObjective(all, o).first;
        final loanAmount = o.type == ObjectiveType.loan
            ? await db.watchTotalAmountObjectiveLoan(all, o).first
            : null;
        final p = calculateObjectiveProgress(
          objective: o,
          allWallets: all,
          towardsObjective: towards,
          loanAmount: loanAmount,
          hasData: true,
        );
        result.add(FinanceObjective(
          name: o.name,
          isLoan: o.type == ObjectiveType.loan,
          lentByUser: o.type == ObjectiveType.loan ? o.income : null,
          target: p.amount,
          reached: p.total,
          percentage: p.percentage,
          endDate: o.endDate,
          differenceOnly: getIsDifferenceOnlyLoan(o),
        ));
      }
    }
    return result;
  }

  // Current balance of every account: the sum of all rows that have happened.
  Future<List<FinanceBalance>> balances() async {
    final rows = await (db.select(db.transactions)
          ..where((t) => t.paid.equals(true)))
        .get();
    final totals = <String, double>{};
    for (final t in rows) {
      totals[t.walletFk] = (totals[t.walletFk] ?? 0) + t.amount;
    }
    return wallets.map((w) {
      final balance = totals[w.walletPk] ?? 0;
      return FinanceBalance(
          w.name, w.currency, balance, balance * toPrimary(w));
    }).toList();
  }
}

// Pure aggregation over entries, so it is the same everywhere and easy to test.
FinanceSummary summarizeFinance(
  List<FinanceEntry> entries, {
  required DateTime start,
  required DateTime end,
  required String? primaryCurrency,
  FinanceGroupBy groupBy = FinanceGroupBy.none,
  int maxGroups = 25,
  FinanceFilter filter = const FinanceFilter(),
}) {
  double spent = 0, received = 0, transfers = 0, loans = 0, adjustments = 0;
  final spentBy = <String, double>{};
  final receivedBy = <String, double>{};
  final countBy = <String, int>{};

  String key(FinanceEntry e) {
    switch (groupBy) {
      case FinanceGroupBy.category:
        return e.category;
      case FinanceGroupBy.subcategory:
        return e.subCategory ?? "${e.category} (no sub-category)";
      case FinanceGroupBy.account:
        return e.account;
      case FinanceGroupBy.day:
        return _day(e.date);
      case FinanceGroupBy.week:
        return "week of " +
            _day(e.date.subtract(Duration(days: e.date.weekday - 1)));
      case FinanceGroupBy.month:
        return _day(e.date).substring(0, 7);
      case FinanceGroupBy.none:
        return "";
    }
  }

  for (final e in entries) {
    switch (e.kind) {
      case FinanceEntryKind.expense:
        spent += -e.amountPrimary;
      case FinanceEntryKind.income:
        received += e.amountPrimary;
      case FinanceEntryKind.transfer:
        transfers += e.amountPrimary;
        continue;
      case FinanceEntryKind.loan:
        loans += e.amountPrimary;
        continue;
      case FinanceEntryKind.adjustment:
        adjustments += e.amountPrimary;
        continue;
      case FinanceEntryKind.scheduled:
        continue;
    }
    if (groupBy == FinanceGroupBy.none) continue;
    final k = key(e);
    countBy[k] = (countBy[k] ?? 0) + 1;
    if (e.kind == FinanceEntryKind.expense) {
      spentBy[k] = (spentBy[k] ?? 0) - e.amountPrimary;
    } else {
      receivedBy[k] = (receivedBy[k] ?? 0) + e.amountPrimary;
    }
  }

  final timeGrouped = groupBy == FinanceGroupBy.day ||
      groupBy == FinanceGroupBy.week ||
      groupBy == FinanceGroupBy.month;
  var groups = countBy.keys
      .map((k) =>
          FinanceGroup(k, spentBy[k] ?? 0, receivedBy[k] ?? 0, countBy[k]!))
      .toList()
    ..sort((a, b) => timeGrouped
        ? a.name.compareTo(b.name)
        : (b.spent + b.received).compareTo(a.spent + a.received));
  if (groups.length > maxGroups) {
    final rest = groups.sublist(maxGroups);
    groups = groups.sublist(0, maxGroups)
      ..add(FinanceGroup(
        "(${rest.length} more)",
        rest.fold(0.0, (s, g) => s + g.spent),
        rest.fold(0.0, (s, g) => s + g.received),
        rest.fold(0, (s, g) => s + g.count),
      ));
  }

  return FinanceSummary(
    primaryCurrency: primaryCurrency,
    start: start,
    end: end,
    spent: spent,
    received: received,
    transfersNet: transfers,
    loansNet: loans,
    adjustmentsNet: adjustments,
    count: entries
        .where((e) =>
            e.kind == FinanceEntryKind.expense ||
            e.kind == FinanceEntryKind.income)
        .length,
    groups: groups,
    filter: filter,
  );
}
