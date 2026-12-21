import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiFinance.dart';
import 'package:budget/struct/databaseGlobal.dart' as global;
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' show Value;

// A small, known March 2026 on an in-memory database, shared by the finance tests.
// The primary currency is USD and the "Euro" account converts at 2 (1 EUR = 2 USD) through the
// app's own conversion (FinanceFacts.load), so a conversion mistake shows up in the numbers.

Future<void> insertWallet(FinanceDatabase db, String pk, String name,
        String currency, int order) =>
    db.into(db.wallets).insert(WalletsCompanion.insert(
        name: name,
        order: order,
        walletPk: Value(pk),
        currency: Value(currency)));

Future<void> insertCategory(
        FinanceDatabase db, String pk, String name, int order,
        {String? main}) =>
    db.into(db.categories).insert(CategoriesCompanion.insert(
        name: name,
        order: order,
        categoryPk: Value(pk),
        mainCategoryPk: Value(main)));

Future<void> insertTx(
  FinanceDatabase db,
  String pk,
  String name,
  double amount,
  DateTime date, {
  String category = "food",
  String? sub,
  String wallet = "bank",
  bool income = false,
  bool paid = true,
  bool skipPaid = false,
  TransactionSpecialType? type,
  String? paired,
  String? objective,
  String? loan,
  BudgetReoccurence? repeats,
  int? periodLength,
}) =>
    db.into(db.transactions).insert(TransactionsCompanion.insert(
          name: name,
          amount: amount,
          note: "",
          categoryFk: category,
          transactionPk: Value(pk),
          subCategoryFk: Value(sub),
          walletFk: Value(wallet),
          dateCreated: Value(date),
          income: Value(income),
          paid: Value(paid),
          skipPaid: Value(skipPaid),
          type: Value(type),
          pairedTransactionFk: Value(paired),
          objectiveFk: Value(objective),
          objectiveLoanFk: Value(loan),
          reoccurrence: Value(repeats),
          periodLength: Value(periodLength),
        ));

Future<void> insertBudget(
  FinanceDatabase db,
  String pk,
  String name,
  double amount, {
  List<String>? categories,
  bool income = false,
  bool archived = false,
}) =>
    db.into(db.budgets).insert(BudgetsCompanion.insert(
          name: name,
          amount: amount,
          startDate: DateTime(2026, 3, 1),
          endDate: DateTime(2026, 3, 31),
          periodLength: 1,
          order: 0,
          budgetPk: Value(pk),
          reoccurrence: Value(BudgetReoccurence.monthly),
          categoryFks: Value(categories),
          income: Value(income),
          archived: Value(archived),
          walletFk: Value("bank"),
        ));

Future<void> insertObjective(
  FinanceDatabase db,
  String pk,
  String name,
  double amount, {
  required ObjectiveType type,
  required bool income,
}) =>
    db.into(db.objectives).insert(ObjectivesCompanion.insert(
          name: name,
          amount: amount,
          order: 0,
          objectivePk: Value(pk),
          type: Value(type),
          income: Value(income),
          walletFk: Value("bank"),
        ));

final marchStart = DateTime(2026, 3, 1);
final marchEnd = DateTime(2026, 3, 31);

Future<FinanceFacts> seedMarch2026(FinanceDatabase db) async {
  await insertWallet(db, "bank", "Bank", "USD", 0);
  await insertWallet(db, "euro", "Euro", "EUR", 1);
  await insertWallet(db, "savings", "Savings", "USD", 2);
  await insertCategory(db, "food", "Food", 0);
  await insertCategory(db, "coffee", "Coffee", 1, main: "food");
  await insertCategory(db, "salary", "Salary", 2);
  await insertCategory(db, "0", "Balance Correction", 3);
  await insertCategory(db, "other", "Other", 4);
  // the app's own conversion reads these: 1 EUR = 1 / 0.5 = 2 USD
  appStateSettings = {
    "selectedWalletPk": "bank",
    "customCurrencyAmounts": {"EUR": 0.5},
  };
  global.database = db; // getBudgetDate reads the global database
  final facts = await FinanceFacts.load(db);
  await insertTx(db, "e1", "Groceries", -50, DateTime(2026, 3, 5, 12));
  await insertTx(db, "e2", "Latte", -10, DateTime(2026, 3, 6, 9),
      sub: "coffee", wallet: "euro");
  await insertTx(db, "i1", "Pay", 1000, DateTime(2026, 3, 1, 8),
      category: "salary", income: true);
  // a transfer: 200 USD out of Bank, 100 EUR (= 200 USD) into Euro
  await insertTx(db, "t1", "To Euro", -200, DateTime(2026, 3, 8), paired: "t2");
  await insertTx(db, "t2", "From Bank", 100, DateTime(2026, 3, 8),
      wallet: "euro", income: true, paired: "t1");
  await insertTx(db, "s1", "Streaming", -15, DateTime(2026, 3, 20),
      paid: false,
      type: TransactionSpecialType.subscription,
      repeats: BudgetReoccurence.monthly,
      periodLength: 1);
  await insertTx(db, "s2", "Skipped bill", -99, DateTime(2026, 3, 21),
      paid: false, skipPaid: true, type: TransactionSpecialType.upcoming);
  await insertTx(db, "l1", "Lent to Sam", -100, DateTime(2026, 3, 10),
      category: "other", type: TransactionSpecialType.credit);
  await insertTx(db, "a1", "Fix balance", -5, DateTime(2026, 3, 12),
      category: "0");
  await insertTx(db, "f1", "Old groceries", -30, DateTime(2026, 2, 10));

  // scheduled: one overdue, one far away
  await insertTx(db, "u1", "Rent", -800, DateTime(2026, 3, 10),
      category: "other", paid: false, type: TransactionSpecialType.upcoming);
  await insertTx(db, "u2", "Insurance", -300, DateTime(2026, 6, 1),
      category: "other", paid: false, type: TransactionSpecialType.upcoming);
  // a savings goal contribution and a loan repayment, both in February
  await insertObjective(db, "vac", "Vacation", 500,
      type: ObjectiveType.goal, income: true);
  await insertObjective(db, "sam", "Sam owes me", 100,
      type: ObjectiveType.loan, income: true);
  await insertTx(db, "g1", "Vacation fund", 120, DateTime(2026, 2, 3),
      category: "salary", wallet: "savings", income: true, objective: "vac");
  await insertTx(db, "r1", "Sam paid back", 40, DateTime(2026, 2, 4),
      category: "other", wallet: "savings", income: true, loan: "sam");
  // budgets
  await insertBudget(db, "b-food", "Food budget", 100, categories: ["food"]);
  await insertBudget(db, "b-pay", "Paycheck target", 1000,
      categories: ["salary"], income: true);
  await insertBudget(db, "b-old", "Old budget", 50,
      categories: ["food"], archived: true);
  return facts;
}
