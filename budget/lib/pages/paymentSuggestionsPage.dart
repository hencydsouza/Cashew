import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/paymentSuggestionSources.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/noResults.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:drift/drift.dart' show Value;
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

// The house surface colour, in both Material You and normal mode.
Color _surfaceColor(BuildContext context) => appStateSettings["materialYou"]
    ? dynamicPastel(context, Theme.of(context).colorScheme.secondaryContainer,
        amountLight: 0.2, amountDark: 0.6)
    : getColor(context, "lightDarkAccent");

/// Records what the user finally chose, which is what later suggestions learn from.
Future<void> _markAccepted(
        PaymentSuggestion suggestion, Transaction saved) =>
    database.createOrUpdatePaymentSuggestion(suggestion.copyWith(
      status: PaymentSuggestionStatus.accepted,
      title: Value(saved.name),
      amount: Value(saved.amount.abs()),
      isIncome: saved.income,
      categoryFk: Value(saved.categoryFk),
      walletFk: Value(saved.walletFk),
      transactionFk: Value(saved.transactionPk),
    ));

class PaymentSuggestionsPage extends StatefulWidget {
  const PaymentSuggestionsPage({super.key});

  @override
  State<PaymentSuggestionsPage> createState() => _PaymentSuggestionsPageState();
}

class _PaymentSuggestionsPageState extends State<PaymentSuggestionsPage> {
  bool _reading = false;

  Future<void> _readNow() async {
    setState(() => _reading = true);
    await scanForPaymentSuggestions(force: true);
    if (mounted) setState(() => _reading = false);
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      dragDownToDismiss: true,
      title: "payment-suggestions".tr(),
      listWidgets: [
        // Messages not yet read by the AI, with the reason when the last try failed
        StreamBuilder<List<PaymentSuggestion>>(
          stream: database
              .watchPaymentSuggestions(PaymentSuggestionStatus.waiting),
          builder: (context, snapshot) {
            final count = snapshot.data?.length ?? 0;
            if (count == 0) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: 20, vertical: 5),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextFont(
                    text: "payment-suggestions-waiting"
                        .tr(namedArgs: {"count": count.toString()}),
                    fontSize: 15,
                    maxLines: 2,
                  ),
                  if (paymentSuggestionsError != null && _reading == false)
                    TextFont(
                      text: aiErrorMessage(paymentSuggestionsError!),
                      fontSize: 13,
                      maxLines: 5,
                      textColor: Theme.of(context).colorScheme.error,
                    ),
                  const SizedBox(height: 8),
                  Button(
                    label: "payment-suggestions-read-now".tr(),
                    disabled: _reading,
                    onTap: _readNow,
                  ),
                ],
              ),
            );
          },
        ),
        StreamBuilder<List<PaymentSuggestion>>(
          stream: database
              .watchPaymentSuggestions(PaymentSuggestionStatus.pending),
          builder: (context, snapshot) {
            final suggestions = snapshot.data ?? [];
            if (snapshot.hasData && suggestions.isEmpty)
              return NoResults(message: "payment-suggestions-empty".tr());
            return Column(
              children: [
                for (final suggestion in suggestions)
                  PaymentSuggestionEntry(
                      key: ValueKey(suggestion.paymentSuggestionPk),
                      suggestion: suggestion),
              ],
            );
          },
        ),
      ],
    );
  }
}

class PaymentSuggestionEntry extends StatelessWidget {
  const PaymentSuggestionEntry({super.key, required this.suggestion});
  final PaymentSuggestion suggestion;

  Future<(TransactionCategory?, TransactionWallet?)> _load() async => (
        suggestion.categoryFk == null
            ? null
            : await database.getCategoryInstanceOrNull(suggestion.categoryFk!),
        suggestion.walletFk == null
            ? null
            : await database.getWalletInstanceOrNull(suggestion.walletFk!),
      );

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<(TransactionCategory?, TransactionWallet?)>(
      future: _load(),
      builder: (context, snapshot) {
        if (snapshot.hasData == false) return const SizedBox.shrink();
        final (category, wallet) = snapshot.data!;
        final double amount = suggestion.amount ?? 0;
        final bool currencyDiffers = suggestion.currency != null &&
            wallet?.currency != null &&
            suggestion.currency!.toLowerCase() !=
                wallet!.currency!.toLowerCase();
        // One tap only when nothing is left to fill in or to check by hand
        final bool canAdd = amount > 0 &&
            category != null &&
            wallet != null &&
            currencyDiffers == false &&
            suggestion.kind == null; // card bills and subscriptions need a decision
        final flags = [
          if (suggestion.possibleDuplicate)
            "payment-suggestion-possible-duplicate".tr(),
          if ((suggestion.confidence ?? 0) < 0.6)
            "payment-suggestion-check".tr(),
          if (currencyDiffers) "payment-suggestion-currency-differs".tr(),
          if (suggestion.kind == "cardBill") "payment-suggestion-card-bill".tr(),
          if (suggestion.kind == "subscription")
            "payment-suggestion-recurring".tr(),
        ];
        return Padding(
          padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 13, vertical: 5),
          child: Container(
            decoration: BoxDecoration(
              color: _surfaceColor(context),
              borderRadius: BorderRadiusDirectional.circular(18),
            ),
            padding: const EdgeInsetsDirectional.all(15),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFont(
                        text: suggestion.title ?? "",
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        maxLines: 2,
                      ),
                    ),
                    const SizedBox(width: 10),
                    TextFont(
                      text: (suggestion.isIncome ? "+" : "-") +
                          convertToMoney(
                              Provider.of<AllWallets>(context), amount,
                              currencyKey: wallet?.currency),
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                TextFont(
                  text: (category?.name ??
                          "payment-suggestion-no-category".tr()) +
                      " · " +
                      (wallet?.name ?? ""),
                  fontSize: 14,
                  maxLines: 2,
                  textColor: getColor(context, "textLight"),
                ),
                TextFont(
                  text: ("payment-suggestion-source-" + suggestion.source)
                          .tr() +
                      " · " +
                      DateFormat.MMMd(context.locale.toString())
                          .add_jm()
                          .format(suggestion.dateReceived),
                  fontSize: 13,
                  textColor: getColor(context, "textLight"),
                ),
                if (flags.isNotEmpty)
                  TextFont(
                    text: flags.join(" · "),
                    fontSize: 13,
                    maxLines: 4,
                    textColor: Theme.of(context).colorScheme.error,
                  ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Button(
                        label: "dismiss".tr(),
                        expandedLayout: true,
                        fontSize: 14,
                        padding: const EdgeInsetsDirectional.symmetric(
                            horizontal: 5, vertical: 10),
                        color: Theme.of(context).colorScheme.surface,
                        textColor: Theme.of(context).colorScheme.onSurface,
                        onTap: () => database.createOrUpdatePaymentSuggestion(
                            suggestion.copyWith(
                                status: PaymentSuggestionStatus.dismissed)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Button(
                        label: "edit".tr(),
                        expandedLayout: true,
                        fontSize: 14,
                        padding: const EdgeInsetsDirectional.symmetric(
                            horizontal: 5, vertical: 10),
                        color: Theme.of(context).colorScheme.surface,
                        textColor: Theme.of(context).colorScheme.onSurface,
                        onTap: () => pushRoute(
                          context,
                          AddTransactionPage(
                            selectedAmount: amount == 0 ? null : amount,
                            selectedIncome: suggestion.isIncome,
                            selectedTitle: suggestion.title,
                            selectedCategory: category,
                            selectedWallet: wallet,
                            selectedDate: suggestion.dateReceived,
                            // A recurring payment opens as a subscription to set up
                            selectedType: suggestion.kind == "subscription"
                                ? TransactionSpecialType.subscription
                                : null,
                            startInitialAddTransactionSequence: false,
                            routesToPopAfterDelete: RoutesToPopAfterDelete.None,
                            onTransactionSaved: (saved) =>
                                _markAccepted(suggestion, saved),
                          ),
                        ),
                      ),
                    ),
                    if (canAdd) const SizedBox(width: 8),
                    if (canAdd)
                      Expanded(
                        child: Button(
                          label: "add".tr(),
                          expandedLayout: true,
                          fontSize: 14,
                          padding: const EdgeInsetsDirectional.symmetric(
                              horizontal: 5, vertical: 10),
                          onTap: () => _add(category, wallet),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _add(
      TransactionCategory category, TransactionWallet wallet) async {
    final String title = (suggestion.title ?? "").trim();
    final int? rowId = await database.createOrUpdateTransaction(
      insert: true,
      Transaction(
        transactionPk: "-1",
        name: title,
        amount: (suggestion.amount ?? 0).abs() * (suggestion.isIncome ? 1 : -1),
        note: "",
        categoryFk: category.categoryPk,
        walletFk: wallet.walletPk,
        dateCreated: suggestion.dateReceived,
        dateTimeModified: DateTime.now(),
        income: suggestion.isIncome,
        paid: true,
        skipPaid: false,
        methodAdded: MethodAdded.suggestion,
      ),
    );
    if (rowId == null) return;
    await _markAccepted(
        suggestion, await database.getTransactionFromRowId(rowId));
    if (title.isNotEmpty) await addAssociatedTitles(title, category);
    openSnackbar(SnackbarMessage(
      title: "payment-suggestion-added".tr(),
      description: title,
      icon: appStateSettings["outlinedIcons"]
          ? Icons.check_circle_outline
          : Icons.check_circle_rounded,
    ));
  }
}

/// Home screen prompt, shown only while suggestions are waiting for a decision.
class HomePagePaymentSuggestions extends StatelessWidget {
  const HomePagePaymentSuggestions({super.key});

  @override
  Widget build(BuildContext context) {
    if (aiFeatureAllowed("suggestions") == false)
      return const SizedBox.shrink();
    return StreamBuilder<List<PaymentSuggestion>>(
      stream:
          database.watchPaymentSuggestions(PaymentSuggestionStatus.pending),
      builder: (context, snapshot) {
        final count = snapshot.data?.length ?? 0;
        if (count == 0) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsetsDirectional.only(
              start: 13, end: 13, bottom: 13),
          child: Tappable(
            color: _surfaceColor(context),
            borderRadius: 15,
            onTap: () => pushRoute(context, const PaymentSuggestionsPage()),
            child: Padding(
              padding: const EdgeInsetsDirectional.symmetric(
                  horizontal: 17, vertical: 13),
              child: Row(
                children: [
                  Icon(
                    appStateSettings["outlinedIcons"]
                        ? Icons.sms_outlined
                        : Icons.sms_rounded,
                    color: Theme.of(context).colorScheme.secondary,
                  ),
                  const SizedBox(width: 13),
                  Expanded(
                    child: TextFont(
                      text: "payment-suggestions-home"
                          .tr(namedArgs: {"count": count.toString()}),
                      fontSize: 16,
                      maxLines: 2,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
