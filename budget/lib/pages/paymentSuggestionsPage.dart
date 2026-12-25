import 'package:budget/colors.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/functions.dart';
import 'package:budget/pages/addTransactionPage.dart';
import 'package:budget/pages/addWalletPage.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/paymentSuggestionPipeline.dart';
import 'package:budget/struct/paymentSuggestionSources.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/framework/popupFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/noResults.dart';
import 'package:budget/widgets/openBottomSheet.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/selectCategory.dart';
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

class PaymentSuggestionsPage extends StatefulWidget {
  const PaymentSuggestionsPage({super.key});

  @override
  State<PaymentSuggestionsPage> createState() => _PaymentSuggestionsPageState();
}

class _PaymentSuggestionsPageState extends State<PaymentSuggestionsPage> {
  bool _reading = false;
  // Null while not selecting; otherwise the keys of the ticked suggestions.
  Set<String>? _selected;

  Future<void> _readAgain(int count) async {
    final confirmed = await openPopup(
      context,
      title: "payment-suggestions-read-again".tr(),
      description: "payment-suggestions-read-again-description"
          .tr(namedArgs: {"count": count.toString()}),
      onSubmitLabel: "payment-suggestions-read-again".tr(),
      onSubmit: () => popRoute(context, true),
      onCancelLabel: "cancel".tr(),
      onCancel: () => popRoute(context, false),
    );
    if (confirmed != true) return;
    setState(() => _reading = true);
    try {
      await rereadSmsSuggestions();
    } catch (e) {
      // No SMS permission ends up here: nothing was changed.
      print("Error reading suggestions again: " + e.toString());
    }
    if (mounted) setState(() => _reading = false);
  }

  List<PaymentSuggestion> _ticked(List<PaymentSuggestion> all) => all
      .where((s) => _selected!.contains(s.paymentSuggestionPk))
      .toList();

  Future<void> _dismissSelected(List<PaymentSuggestion> all) async {
    for (final suggestion in _ticked(all))
      await database.createOrUpdatePaymentSuggestion(
          suggestion.copyWith(status: PaymentSuggestionStatus.dismissed));
    if (mounted) setState(() => _selected = null);
  }

  void _addSelected(List<PaymentSuggestion> all) {
    final chosen = _ticked(all);
    openBottomSheet(
      context,
      PopupFramework(
        title: "select-category".tr(),
        child: SelectCategory(
          addButton: false,
          setSelectedCategory: (category) async {
            int added = 0;
            for (final suggestion in chosen) {
              final wallet = suggestion.walletFk == null
                  ? null
                  : await database
                      .getWalletInstanceOrNull(suggestion.walletFk!);
              // Same rule as the one-tap Add: card bills, subscriptions and anything
              // with a doubt about the amount stay behind for a decision by hand.
              if ((suggestion.amount ?? 0) <= 0 ||
                  wallet == null ||
                  suggestion.kind != null ||
                  (suggestion.currency != null &&
                      wallet.currency != null &&
                      suggestion.currency!.toLowerCase() !=
                          wallet.currency!.toLowerCase())) continue;
              if (await addSuggestionAsTransaction(database, suggestion,
                      categoryFk: category.categoryPk,
                      walletFk: wallet.walletPk) !=
                  null) added++;
            }
            if (mounted) setState(() => _selected = null);
            openSnackbar(SnackbarMessage(
              title: "payment-suggestions-bulk-added".tr(namedArgs: {
                "added": added.toString(),
                "skipped": (chosen.length - added).toString()
              }),
              icon: appStateSettings["outlinedIcons"]
                  ? Icons.check_circle_outline
                  : Icons.check_circle_rounded,
            ));
          },
        ),
      ),
    );
  }

  // Two buttons to a row, each half the width.
  Widget _toolGrid(List<Widget> buttons) => Column(children: [
        for (int i = 0; i < buttons.length; i += 2)
          Padding(
            padding: const EdgeInsetsDirectional.only(bottom: 8),
            child: Row(children: [
              Expanded(child: buttons[i]),
              const SizedBox(width: 8),
              Expanded(child: buttons[i + 1]),
            ]),
          ),
      ]);

  Widget _toolButton(String label, VoidCallback? onTap) => Button(
        label: label,
        expandedLayout: true,
        fontSize: 14,
        padding:
            const EdgeInsetsDirectional.symmetric(horizontal: 14, vertical: 9),
        color: _surfaceColor(context),
        textColor: Theme.of(context).colorScheme.onSurface,
        disabled: onTap == null,
        onTap: onTap ?? () {},
      );

  Future<void> _readNow() async {
    setState(() => _reading = true);
    await scanForPaymentSuggestions(force: true);
    // One read takes a limited number of messages: keep going until none are left.
    if (paymentSuggestionsError == null) await readAllPaymentSuggestions();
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
            final selected = _selected;
            final int ticked = selected == null ? 0 : _ticked(suggestions).length;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (suggestions.isNotEmpty)
                  Padding(
                    padding: const EdgeInsetsDirectional.symmetric(
                        horizontal: 13, vertical: 5),
                    child: _toolGrid(selected == null
                          ? [
                              _toolButton("select".tr(),
                                  () => setState(() => _selected = {})),
                              _toolButton(
                                  "payment-suggestions-read-again".tr(),
                                  _reading
                                      ? null
                                      : () => _readAgain(suggestions.length)),
                            ]
                          : [
                              _toolButton(
                                  "select-all".tr(),
                                  () => setState(() => _selected = {
                                        for (final s in suggestions)
                                          s.paymentSuggestionPk
                                      })),
                              _toolButton("dismiss".tr() + " ($ticked)",
                                  ticked == 0
                                      ? null
                                      : () => _dismissSelected(suggestions)),
                              _toolButton(
                                  "payment-suggestions-add-with-category".tr() +
                                      " ($ticked)",
                                  ticked == 0
                                      ? null
                                      : () => _addSelected(suggestions)),
                              _toolButton("cancel".tr(),
                                  () => setState(() => _selected = null)),
                            ]),
                  ),
                for (final suggestion in suggestions)
                  if (selected == null)
                    PaymentSuggestionEntry(
                        key: ValueKey(suggestion.paymentSuggestionPk),
                        suggestion: suggestion)
                  else
                    GestureDetector(
                      key: ValueKey(suggestion.paymentSuggestionPk),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => setState(() =>
                          selected.remove(suggestion.paymentSuggestionPk) ||
                              selected.add(suggestion.paymentSuggestionPk)),
                      child: PaymentSuggestionEntry(
                          suggestion: suggestion,
                          selected: selected
                              .contains(suggestion.paymentSuggestionPk)),
                    ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class PaymentSuggestionEntry extends StatelessWidget {
  const PaymentSuggestionEntry(
      {super.key, required this.suggestion, this.selected});
  final PaymentSuggestion suggestion;
  // Null outside selection mode. In it the card shows a tick and no buttons.
  final bool? selected;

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
        // A card bill can be added as a transfer when both accounts are clear
        final transfer = suggestion.kind == "cardBill" && amount > 0
            ? cardBillTransfer(
                suggestion,
                Provider.of<AllWallets>(context).indexedByPk.values.toList(),
                appStateSettings["selectedWalletPk"])
            : null;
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
                    if (selected != null)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(end: 10),
                        child: Icon(
                          selected!
                              ? Icons.check_circle_rounded
                              : Icons.circle_outlined,
                          color: Theme.of(context).colorScheme.secondary,
                        ),
                      ),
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
                if (selected == null) const SizedBox(height: 10),
                if (selected == null)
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
                                markSuggestionAccepted(
                                    database, suggestion, saved),
                          ),
                        ),
                      ),
                    ),
                    if (transfer != null) const SizedBox(width: 8),
                    if (transfer != null)
                      Expanded(
                        child: Button(
                          label: "payment-suggestion-add-transfer".tr(),
                          expandedLayout: true,
                          fontSize: 14,
                          padding: const EdgeInsetsDirectional.symmetric(
                              horizontal: 5, vertical: 10),
                          onTap: () => _addTransfer(transfer.$1, transfer.$2),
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

  // The same two paired transactions the app's own "transfer balance" makes.
  Future<void> _addTransfer(TransactionWallet from, TransactionWallet card) async {
    final double amount = (suggestion.amount ?? 0).abs();
    final String note =
        "transferred-balance".tr() + "\n" + from.name + " → " + card.name;
    final String? toPk = await createCorrectionTransaction(
      amount,
      card,
      note: note,
      dateTime: suggestion.dateReceived.add(const Duration(seconds: 1)),
      title: card.name + " " + "transfer-in".tr(),
    );
    if (toPk == null) return;
    final String? fromPk = await createCorrectionTransaction(
      -amount,
      from,
      pairedTransactionFk: toPk,
      note: note,
      dateTime: suggestion.dateReceived,
      title: from.name + " " + "transfer-out".tr(),
    );
    await database.createOrUpdatePaymentSuggestion(suggestion.copyWith(
        status: PaymentSuggestionStatus.accepted,
        walletFk: Value(card.walletPk),
        transactionFk: Value(fromPk ?? toPk)));
    openSnackbar(SnackbarMessage(
      title: "payment-suggestion-transfer-added".tr(),
      description: from.name + " → " + card.name,
      icon: appStateSettings["outlinedIcons"]
          ? Icons.check_circle_outline
          : Icons.check_circle_rounded,
    ));
  }

  Future<void> _add(
      TransactionCategory category, TransactionWallet wallet) async {
    final String title = (suggestion.title ?? "").trim();
    if (await addSuggestionAsTransaction(database, suggestion,
            categoryFk: category.categoryPk, walletFk: wallet.walletPk) ==
        null) return;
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
