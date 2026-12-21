import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart' show absoluteZero;
import 'package:budget/struct/currencyFunctions.dart';
import 'package:budget/struct/settings.dart';

// Rules about budgets and objectives that the screens AND the AI both rely on. They live
// here, not in a page, so there is exactly one definition of what "spent" or "progress"
// means. (The pages re-export these names, so existing imports keep working.)

// Spent on a budget is its total times this: expense budgets hold negative totals.
int determineBudgetPolarity(Budget budget) {
  if (budget.income == true) {
    return 1;
  } else {
    return -1;
  }
}

// This defines what a difference only loan can be
bool getIsDifferenceOnlyLoan(Objective objective) {
  return objective.amount == -1 &&
      objective.type == ObjectiveType.loan &&
      appStateSettings["longTermLoansDifferenceFeature"] == true;
}

// negative to collect / you are owed
// positive to pay back / you owe
double getDifferenceOfLoan(
    Objective objective, double totalAmount, double objectiveAmount) {
  return objective.income
      ? totalAmount - objectiveAmount
      : objectiveAmount - totalAmount;
}

class ObjectiveProgress {
  // The goal or loan size, the amount reached so far, and amount / total (0 to 1+).
  // Signed as the app shows them. All in the primary currency.
  final double amount;
  final double total;
  final double percentage;
  const ObjectiveProgress(this.amount, this.total, this.percentage);
}

// `towardsObjective` is database.watchTotalTowardsObjective and `loanAmount` is
// database.watchTotalAmountObjectiveLoan (loans only), both already converted to the
// primary currency. `hasData` is false while either is still loading.
ObjectiveProgress calculateObjectiveProgress({
  required Objective objective,
  required AllWallets allWallets,
  required double? towardsObjective,
  required double? loanAmount,
  required bool hasData,
}) {
  if (objective.type == ObjectiveType.loan) {
    double objectiveAmount = loanAmount ?? 0;
    if (getIsDifferenceOnlyLoan(objective) == false) {
      double objectiveAmountConverted = objective.amount *
          amountRatioToPrimaryCurrency(
            allWallets,
            allWallets.indexedByPk[objective.walletFk]?.currency,
          );
      objectiveAmount = objectiveAmount +
          (objectiveAmountConverted * (objective.income ? -1 : 1));
    }
    double totalAmount = ((towardsObjective ?? 0) - (loanAmount ?? 0)) * -1;
    double percentageTowardsGoal =
        objectiveAmount == 0 ? 0 : totalAmount / objectiveAmount;
    percentageTowardsGoal = absoluteZero(percentageTowardsGoal);
    if (getIsDifferenceOnlyLoan(objective)) {
      int numberDecimals = allWallets
              .indexedByPk[appStateSettings["selectedWalletPk"]]?.decimals ??
          2;
      if ((double.tryParse(getDifferenceOfLoan(
                      objective, totalAmount, objectiveAmount)
                  .abs()
                  .toStringAsFixed(numberDecimals)) ==
              0) &&
          hasData)
        percentageTowardsGoal = 1;
      else
        percentageTowardsGoal = 0;
    }
    return ObjectiveProgress(
        objectiveAmount * (objective.income ? -1 : 1),
        totalAmount * (objective.income ? -1 : 1),
        percentageTowardsGoal);
  }
  double objectiveAmount = objectiveAmountToPrimaryCurrency(allWallets, objective);
  double totalAmount = towardsObjective ?? 0;
  if (objective.income == false) totalAmount = totalAmount * -1;
  double percentageTowardsGoal =
      objectiveAmount == 0 ? 0 : totalAmount / objectiveAmount;
  percentageTowardsGoal = absoluteZero(percentageTowardsGoal);
  return ObjectiveProgress(objectiveAmount, totalAmount, percentageTowardsGoal);
}
