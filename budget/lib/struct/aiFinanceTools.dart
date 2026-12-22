import 'package:budget/struct/aiFinance.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:budget/struct/databaseGlobal.dart';

// Read-only AI tools over the finance layer (aiFinance.dart). Each tool is only a JSON
// schema, argument validation and a call into that layer: no tool interprets money itself,
// so they cannot disagree with each other or with the app.

const String _CONVENTIONS =
    "Amounts are signed: negative is money out, positive is money in. 'spent' and 'received' "
    "count ordinary spending and income only. Transfers between the user's own accounts, loans "
    "and balance adjustments are reported separately and are NOT spending or income. Amounts "
    "in the primary currency are the only ones that can be added across accounts. Only "
    "transactions that have already happened are included.";

// ---- argument helpers (shared by every tool) -------------------------------------------

class _Args {
  final Map<String, dynamic> raw;
  const _Args(this.raw);

  String? string(String key) {
    final v = raw[key];
    return v is String && v.trim().isNotEmpty ? v.trim() : null;
  }

  double? number(String key) {
    final v = raw[key];
    if (v == null) return null;
    final n = v is num ? v.toDouble() : double.tryParse(v.toString());
    if (n == null) throw "'$key' must be a number";
    return n;
  }

  int limit(String key, {required int fallback, required int max}) {
    final n = number(key)?.toInt() ?? fallback;
    return n.clamp(1, max);
  }

  // Throws a message the model can read and correct itself from.
  T? choice<T extends Enum>(String key, List<T> values) {
    final v = string(key);
    if (v == null) return null;
    for (final value in values) {
      if (value.name == v) return value;
    }
    throw "'$key' must be one of: ${values.map((e) => e.name).join(", ")}";
  }

  DateTime? date(String key) {
    final v = string(key);
    if (v == null) return null;
    final parsed = DateTime.tryParse(v);
    if (parsed == null) throw "'$key' must be a date like 2026-03-31";
    return DateTime(parsed.year, parsed.month, parsed.day);
  }
}

enum FinancePeriod {
  this_week,
  last_week,
  this_month,
  last_month,
  last_30_days,
  this_year,
  last_year,
  all_time,
}

// A named period or explicit from/to dates (explicit dates win). Defaults to this month.
({DateTime start, DateTime end}) resolveFinanceRange(
    Map<String, dynamic> raw, DateTime now) {
  final args = _Args(raw);
  final today = DateTime(now.year, now.month, now.day);
  final from = args.date("from");
  final to = args.date("to");
  if (from != null || to != null) {
    final start = from ?? DateTime(2000);
    final end = to ?? today;
    if (end.isBefore(start)) throw "'to' must not be before 'from'";
    return (start: start, end: end);
  }
  final monday = today.subtract(Duration(days: today.weekday - 1));
  switch (
      args.choice("period", FinancePeriod.values) ?? FinancePeriod.this_month) {
    case FinancePeriod.this_week:
      return (start: monday, end: monday.add(Duration(days: 6)));
    case FinancePeriod.last_week:
      return (
        start: monday.subtract(Duration(days: 7)),
        end: monday.subtract(Duration(days: 1))
      );
    case FinancePeriod.this_month:
      return (
        start: DateTime(today.year, today.month, 1),
        end: DateTime(today.year, today.month + 1, 0)
      );
    case FinancePeriod.last_month:
      return (
        start: DateTime(today.year, today.month - 1, 1),
        end: DateTime(today.year, today.month, 0)
      );
    case FinancePeriod.last_30_days:
      return (start: today.subtract(Duration(days: 29)), end: today);
    case FinancePeriod.this_year:
      return (
        start: DateTime(today.year, 1, 1),
        end: DateTime(today.year, 12, 31)
      );
    case FinancePeriod.last_year:
      return (
        start: DateTime(today.year - 1, 1, 1),
        end: DateTime(today.year - 1, 12, 31)
      );
    case FinancePeriod.all_time:
      return (start: DateTime(2000), end: today);
  }
}

FinanceFilter _filterFrom(_Args args) => FinanceFilter(
      category: args.string("category"),
      account: args.string("account"),
      search: args.string("search"),
      kind: args.choice("kind", FinanceEntryKind.values),
      minAmount: args.number("min_amount"),
      maxAmount: args.number("max_amount"),
    );

// ---- schema fragments (shared) ---------------------------------------------------------

Map<String, dynamic> _rangeProperties() => {
      "period": {
        "type": "string",
        "enum": FinancePeriod.values.map((e) => e.name).toList(),
        "description":
            "A named period. Defaults to this_month. Ignored if from/to is given.",
      },
      "from": {
        "type": "string",
        "description": "Start date, YYYY-MM-DD, inclusive."
      },
      "to": {
        "type": "string",
        "description":
            "End date, YYYY-MM-DD, inclusive. Defaults to today when only from is given."
      },
    };

Map<String, dynamic> _filterProperties() => {
      "category": {
        "type": "string",
        "description":
            "Category or sub-category name. A category also matches its sub-categories."
      },
      "account": {"type": "string", "description": "Account (wallet) name."},
      "search": {"type": "string", "description": "Text in the title or note."},
      "kind": {
        "type": "string",
        "enum": FinanceEntryKind.values.map((e) => e.name).toList(),
        "description": "Only this kind of transaction."
      },
      "min_amount": {
        "type": "number",
        "description": "Smallest size, in the primary currency, ignoring sign."
      },
      "max_amount": {
        "type": "number",
        "description": "Largest size, in the primary currency, ignoring sign."
      },
    };

Map<String, dynamic> _withNotes(Map<String, dynamic> data, [String? extra]) =>
    {...data, "notes": extra == null ? _CONVENTIONS : "$_CONVENTIONS $extra"};

String _isoDay(DateTime d) => d.toIso8601String().substring(0, 10);

// ---- the tools -------------------------------------------------------------------------

// `facts` and `now` are injected so the tools run against any database and clock
// (the app passes the real ones, tests pass an in-memory database).
List<AiTool> buildFinanceTools({
  required Future<FinanceFacts> Function() facts,
  DateTime Function() now = DateTime.now,
}) =>
    [
      AiTool(
        name: "spending_summary",
        description:
            "Totals of what the user spent and received over a period, optionally grouped (by category, "
            "sub-category, account, day, week or month) and filtered. Use this for questions like "
            "'how much did I spend on food last month' or 'compare spending by category'. "
            "Leave the filters empty to get spent, received and net together; a filter such as kind "
            "or category narrows the totals to matching transactions only.",
        parameters: {
          "type": "object",
          "properties": {
            ..._rangeProperties(),
            "group_by": {
              "type": "string",
              "enum": FinanceGroupBy.values.map((e) => e.name).toList(),
              "description": "How to break the totals down. Default none."
            },
            ..._filterProperties(),
          },
        },
        handler: (raw) async {
          final args = _Args(raw);
          final range = resolveFinanceRange(raw, now());
          final f = await facts();
          final filter = _filterFrom(args);
          final entries = await f.entries(
              start: range.start, end: range.end, filter: filter);
          return _withNotes(summarizeFinance(
            entries,
            filter: filter,
            start: range.start,
            end: range.end,
            primaryCurrency: f.primaryCurrency,
            groupBy: args.choice("group_by", FinanceGroupBy.values) ??
                FinanceGroupBy.none,
          ).toJson());
        },
      ),
      AiTool(
        name: "list_transactions",
        description:
            "Individual transactions over a period, filtered and capped. Use this to look at specific "
            "purchases, find the biggest ones or check one merchant. For totals use spending_summary.",
        parameters: {
          "type": "object",
          "properties": {
            ..._rangeProperties(),
            ..._filterProperties(),
            "sort": {
              "type": "string",
              "enum": ["newest", "largest"],
              "description": "Default newest."
            },
            "limit": {
              "type": "integer",
              "description": "How many to return. Default 25, at most 100."
            },
          },
        },
        handler: (raw) async {
          final args = _Args(raw);
          final range = resolveFinanceRange(raw, now());
          final limit = args.limit("limit", fallback: 25, max: 100);
          final f = await facts();
          final entries = await f.entries(
              start: range.start, end: range.end, filter: _filterFrom(args));
          if (args.string("sort") == "largest") {
            entries.sort((a, b) =>
                b.amountPrimary.abs().compareTo(a.amountPrimary.abs()));
          }
          return _withNotes({
            "from": range.start.toIso8601String().substring(0, 10),
            "to": range.end.toIso8601String().substring(0, 10),
            if (f.primaryCurrency != null) "currency": f.primaryCurrency,
            "total_matching": entries.length,
            "returned": entries.length < limit ? entries.length : limit,
            "transactions": entries.take(limit).map((e) => e.toJson()).toList(),
          });
        },
      ),
      AiTool(
        name: "wallet_balances",
        description:
            "The current balance of every account, and the total in the primary currency.",
        parameters: {"type": "object", "properties": {}},
        handler: (raw) async {
          final f = await facts();
          final balances = await f.balances();
          return _withNotes({
            if (f.primaryCurrency != null) "currency": f.primaryCurrency,
            "total_in_primary_currency": double.parse(balances
                .fold<double>(0, (s, b) => s + b.balancePrimary)
                .toStringAsFixed(2)),
            "accounts": balances.map((b) => b.toJson()).toList(),
          });
        },
      ),
      AiTool(
        name: "budget_status",
        description:
            "Every active budget for its current period: the limit, how much is used, how much is left "
            "and whether it is over. Use this for questions about budgets. Optionally name one budget.",
        parameters: {
          "type": "object",
          "properties": {
            "name": {
              "type": "string",
              "description": "Only budgets whose name contains this text."
            },
          },
        },
        handler: (raw) async {
          final name = _Args(raw).string("name")?.toLowerCase();
          final current = now();
          final f = await facts();
          final budgets = (await f.budgets(now: current))
              .where((b) => name == null || b.name.toLowerCase().contains(name))
              .toList();
          return _withNotes({
            "as_of": _isoDay(current),
            if (f.primaryCurrency != null) "currency": f.primaryCurrency,
            "budgets": budgets.map((b) => b.toJson()).toList(),
          });
        },
      ),
      AiTool(
        name: "upcoming_payments",
        description:
            "Scheduled items that have NOT happened yet: overdue and upcoming bills, subscriptions and "
            "repeating payments due within the next N days (default 30), soonest first.",
        parameters: {
          "type": "object",
          "properties": {
            "days": {
              "type": "integer",
              "description": "How far ahead to look. Default 30, at most 365."
            },
          },
        },
        handler: (raw) async {
          final days = _Args(raw).limit("days", fallback: 30, max: 365);
          final current = now();
          final today = DateTime(current.year, current.month, current.day);
          final f = await facts();
          final items = await f.scheduled(now: current, days: days);
          final out = items
              .map((e) => e.amountPrimary)
              .where((a) => a < 0)
              .fold<double>(0, (s, a) => s - a);
          final incoming = items
              .map((e) => e.amountPrimary)
              .where((a) => a > 0)
              .fold<double>(0, (s, a) => s + a);
          return _withNotes({
            "from": _isoDay(today),
            "to": _isoDay(today.add(Duration(days: days))),
            if (f.primaryCurrency != null) "currency": f.primaryCurrency,
            "total_to_pay": double.parse(out.toStringAsFixed(2)),
            "total_to_receive": double.parse(incoming.toStringAsFixed(2)),
            "total_items": items.length,
            "returned": items.length < 50 ? items.length : 50,
            "items": items
                .take(50)
                .map((e) => {
                      ...e.toJson(),
                      if (e.date.isBefore(today)) "overdue": true
                    })
                .toList(),
          }, "These items have NOT happened yet and are not included in any spent or received total.");
        },
      ),
      AiTool(
        name: "goals_and_loans",
        description:
            "Savings or spending goals and loans (money lent to or borrowed from someone), with progress.",
        parameters: {"type": "object", "properties": {}},
        handler: (raw) async {
          final f = await facts();
          final all = await f.objectives();
          return _withNotes({
            if (f.primaryCurrency != null) "currency": f.primaryCurrency,
            "goals":
                all.where((o) => !o.isLoan).map((o) => o.toJson()).toList(),
            "loans": all.where((o) => o.isLoan).map((o) => o.toJson()).toList(),
          });
        },
      ),
    ];

// The app's real wiring. Called once at startup by whichever feature uses the tools.
void registerFinanceTools() {
  for (final tool
      in buildFinanceTools(facts: () => FinanceFacts.load(database))) {
    registerAiTool(tool);
  }
}
