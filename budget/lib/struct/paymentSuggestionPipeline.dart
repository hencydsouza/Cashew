import 'dart:convert';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiModel.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiObservers.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/paymentSuggestions.dart';
import 'package:budget/struct/settings.dart';
import 'package:drift/drift.dart' show Value;
import 'package:langchain/langchain.dart';

/// What every source (SMS, notification, email) hands in. [id] is that source's own
/// id for the message, so the same message is never queued twice.
class PaymentMessage {
  const PaymentMessage({
    required this.source,
    required this.id,
    required this.text,
    required this.received,
    this.sender,
  });
  final String source;
  final String id;
  final String text;
  final DateTime received;
  final String? sender;
}

/// Keeps a message for the AI if it looks like a payment and was not seen before.
/// Nothing is sent anywhere here.
Future<bool> queuePaymentMessage(
    FinanceDatabase db, PaymentMessage message) async {
  if (!looksLikePayment(message.text)) return false;
  if (await db.hasPaymentSuggestionFrom(message.source, message.id))
    return false;
  await db.createOrUpdatePaymentSuggestion(PaymentSuggestionsCompanion.insert(
    source: message.source,
    sourceMessageId: message.id,
    sender: Value(message.sender),
    rawText: Value(message.text),
    dateReceived: message.received,
    status: PaymentSuggestionStatus.waiting,
  ));
  return true;
}

/// Sends suggestions the user has not decided on back to the AI, so they get what newer
/// rules add. [textById] holds the messages still on the phone, by the source's own id; a
/// suggestion whose message is gone, or would no longer pass the privacy gate, stays as
/// it is. Returns how many were queued again.
Future<int> requeueSuggestions(
    FinanceDatabase db, String source, Map<String, String> textById) async {
  int queued = 0;
  for (final row in await db.getPaymentSuggestions()) {
    final text = textById[row.sourceMessageId];
    if (!canReadAgain(row) ||
        row.source != source ||
        text == null ||
        !looksLikePayment(text)) continue;
    await db.createOrUpdatePaymentSuggestion(row.copyWith(
        status: PaymentSuggestionStatus.waiting,
        rawText: Value(text),
        attempts: 0));
    queued++;
  }
  return queued;
}

/// Undecided suggestions, messages the AI gave up on, and suggestions a second reading
/// turned into "not a payment" can be read again. Decisions the user made cannot.
bool canReadAgain(PaymentSuggestion row) =>
    row.status == PaymentSuggestionStatus.pending ||
    row.status == PaymentSuggestionStatus.failed ||
    (row.status == PaymentSuggestionStatus.notPayment && row.amount != null);

/// Records what the user finally chose, which is what later suggestions learn from.
Future<void> markSuggestionAccepted(
        FinanceDatabase db, PaymentSuggestion suggestion, Transaction saved) =>
    db.createOrUpdatePaymentSuggestion(suggestion.copyWith(
      status: PaymentSuggestionStatus.accepted,
      title: Value(saved.name),
      amount: Value(saved.amount.abs()),
      isIncome: saved.income,
      categoryFk: Value(saved.categoryFk),
      walletFk: Value(saved.walletFk),
      transactionFk: Value(saved.transactionPk),
    ));

/// Adds a suggestion as a transaction and marks it accepted. Null when nothing was saved.
Future<Transaction?> addSuggestionAsTransaction(
  FinanceDatabase db,
  PaymentSuggestion suggestion, {
  required String categoryFk,
  required String walletFk,
}) async {
  final int? rowId = await db.createOrUpdateTransaction(
    insert: true,
    Transaction(
      transactionPk: "-1",
      name: (suggestion.title ?? "").trim(),
      amount: (suggestion.amount ?? 0).abs() * (suggestion.isIncome ? 1 : -1),
      note: "",
      categoryFk: categoryFk,
      walletFk: walletFk,
      dateCreated: suggestion.dateReceived,
      dateTimeModified: DateTime.now(),
      income: suggestion.isIncome,
      paid: true,
      skipPaid: false,
      methodAdded: MethodAdded.suggestion,
    ),
  );
  if (rowId == null) return null;
  final saved = await db.getTransactionFromRowId(rowId);
  await markSuggestionAccepted(db, suggestion, saved);
  return saved;
}

/// For a card bill: the account the money left and the card it paid, or null when
/// either is unclear (then the user decides in Edit). The suggestion's own account is
/// the card or the bank, depending on which side sent the message; the other side is
/// the only card there is, or the account selected in the app.
(TransactionWallet, TransactionWallet)? cardBillTransfer(
    PaymentSuggestion suggestion,
    List<TransactionWallet> wallets,
    String selectedWalletPk) {
  bool isCard(TransactionWallet w) => w.walletType == "creditCard";
  TransactionWallet? byPk(String? pk) {
    for (final w in wallets) if (w.walletPk == pk) return w;
    return null;
  }

  final cards = wallets.where(isCard).toList();
  final own = byPk(suggestion.walletFk);
  final card =
      own != null && isCard(own) ? own : (cards.length == 1 ? cards.single : null);
  final bank = own != null && !isCard(own) ? own : byPk(selectedWalletPk);
  if (card == null || bank == null || isCard(bank)) return null;
  if ((bank.currency ?? "").toLowerCase() != (card.currency ?? "").toLowerCase())
    return null;
  return (bank, card);
}

/// What the model is given besides the message: the user's own lists and a few
/// suggestions they already accepted.
class SuggestionContext {
  const SuggestionContext(this.categories, this.wallets, this.examples);
  final List<TransactionCategory> categories;
  final List<TransactionWallet> wallets;
  final List<PaymentSuggestion> examples;
}

/// Asks the model about one message and returns its reply text.
typedef SuggestionReader = Future<String> Function(
    PaymentSuggestion message, SuggestionContext context);

/// Turns waiting messages into suggestions, oldest first. Returns how many new
/// suggestions were made.
///
/// A reply that cannot be used counts as an attempt, and the message is given up
/// after [maxAttempts]. A request the server calls invalid is skipped, and counts as
/// an attempt only if other messages got through in the same run. Any other error
/// (server down, rate limit, no key) is rethrown and leaves the message waiting,
/// untouched, so an outage never loses a payment.
Future<int> readWaitingSuggestions(
  FinanceDatabase db, {
  required SuggestionReader read,
  required String defaultWalletPk,
  int cap = 20,
  int maxAttempts = 5,
}) async {
  final waiting = (await db.getPaymentSuggestions(
          status: PaymentSuggestionStatus.waiting))
      .reversed
      .take(cap)
      .toList();
  if (waiting.isEmpty) return 0;
  final categories = await db.getAllCategories();
  final wallets = await db.getAllWallets();
  final categoryPks = categories.map((c) => c.categoryPk).toSet();
  final walletPks = wallets.map((w) => w.walletPk).toSet();
  final cardEndings = {
    for (final w in wallets)
      if (w.cardLast4 != null) w.walletPk: w.cardLast4!
  };
  int made = 0;
  int answered = 0;
  final rejected = <PaymentSuggestion>[];
  AiException? rejection;
  Future<void> countAttempt(PaymentSuggestion row) {
    final attempts = row.attempts + 1;
    // A row with an amount was already a suggestion and is only being read again:
    // a bad second reading must not take it away, so it goes back as it was.
    return db.createOrUpdatePaymentSuggestion(attempts >= maxAttempts
        ? row.copyWith(
            attempts: attempts,
            status: row.amount != null
                ? PaymentSuggestionStatus.pending
                : PaymentSuggestionStatus.failed,
            rawText: const Value(null))
        : row.copyWith(attempts: attempts));
  }

  for (final row in waiting) {
    final accepted = await db.getPaymentSuggestions(
        status: PaymentSuggestionStatus.accepted);
    Future<void> finish(PaymentSuggestion changed) =>
        db.createOrUpdatePaymentSuggestion(
            changed.copyWith(rawText: const Value(null)));

    final SuggestionFields fields;
    try {
      fields = parseSuggestionReply(
        decodeSuggestionReply(await read(row,
            SuggestionContext(categories, wallets, accepted.take(5).toList()))),
        categoryPks: categoryPks,
        walletPks: walletPks,
      );
    } on FormatException catch (e) {
      print("Payment suggestion reply not usable: " + e.toString());
      await countAttempt(row);
      continue;
    } on AiException catch (e) {
      // "Invalid request" can be this one message or the whole setup, so move on and
      // decide after the run. Every other error stops the run.
      if (e.key != "ai-request-error") rethrow;
      print("Payment suggestion request rejected: " + e.toString());
      rejected.add(row);
      rejection = e;
      continue;
    }
    answered++;
    if (!fields.isPayment) {
      await finish(row.copyWith(
          status: row.amount != null
              ? PaymentSuggestionStatus.pending // read again: keep it, see countAttempt
              : PaymentSuggestionStatus.notPayment));
      continue;
    }

    final reference =
        fields.referenceId ?? paymentReferenceId(row.rawText ?? "");
    PaymentSuggestion? twin;
    bool possibleDuplicate = false;
    final recent = await db.getPaymentSuggestions(
        receivedAfter: row.dateReceived.subtract(const Duration(days: 1)));
    for (final other in recent) {
      if (other.paymentSuggestionPk == row.paymentSuggestionPk ||
          other.amount == null ||
          !const [
            PaymentSuggestionStatus.pending,
            PaymentSuggestionStatus.accepted,
            PaymentSuggestionStatus.dismissed,
          ].contains(other.status)) continue;
      final match = matchPayments(
        amountA: fields.amount,
        isIncomeA: fields.isIncome,
        timeA: row.dateReceived,
        payeeA: fields.merchant ?? fields.title,
        referenceA: reference,
        amountB: other.amount!,
        isIncomeB: other.isIncome,
        timeB: other.dateReceived,
        payeeB: other.merchant ?? other.title,
        referenceB: other.referenceId,
      );
      if (match == PaymentMatch.same) {
        twin = other;
        break;
      }
      if (match == PaymentMatch.possibleDuplicate) possibleDuplicate = true;
    }
    if (twin != null) {
      // One payment seen twice: the first suggestion stays and takes what this one adds.
      // The message with the bank reference is the richer one, so while the user has
      // not decided yet its account replaces the first one's (often just the fallback).
      final richer = reference != null &&
          twin.referenceId == null &&
          twin.status == PaymentSuggestionStatus.pending;
      await db.createOrUpdatePaymentSuggestion(twin.copyWith(
        referenceId: Value(twin.referenceId ?? reference),
        merchant: Value(twin.merchant ?? fields.merchant),
        walletFk: Value(richer ? fields.walletFk ?? twin.walletFk : twin.walletFk),
        accountHint: Value(
            richer ? fields.accountHint ?? twin.accountHint : twin.accountHint),
        dateReceived: row.dateReceived.isBefore(twin.dateReceived)
            ? row.dateReceived
            : twin.dateReceived,
      ));
      await finish(row.copyWith(status: PaymentSuggestionStatus.duplicate));
      continue;
    }

    // The account the user last picked for this hint (card ending, "UPI"...) wins over
    // the model's guess being empty; the selected account is the last resort.
    String? learnedWallet;
    if (fields.accountHint != null) {
      for (final past in accepted) {
        if (past.accountHint == fields.accountHint &&
            walletPks.contains(past.walletFk)) {
          learnedWallet = past.walletFk;
          break;
        }
      }
    }
    String? kind = fields.isCardBill
        ? "cardBill"
        : fields.isRecurring
            ? "subscription"
            : null;
    final title = cleanSuggestionTitle(fields.title, isIncome: fields.isIncome);
    if (kind == null && fields.isIncome == false) {
      // No recurring wording, but the same payee was paid a similar amount at a regular
      // interval before: suggest a subscription. Not if one is already set up.
      final past = await db.getTransactionsNamed(title,
          after: row.dateReceived.subtract(const Duration(days: 400)));
      final alreadyRepeats = past.any((t) =>
          t.type == TransactionSpecialType.subscription ||
          t.type == TransactionSpecialType.repetitive);
      final similar = past.where((t) =>
          t.income == false &&
          (t.amount.abs() - fields.amount).abs() <= fields.amount * 0.15);
      if (alreadyRepeats == false &&
          recurringPeriod([
                ...similar.map((t) => t.dateCreated),
                row.dateReceived
              ]) !=
              null) kind = "subscription";
    }
    await finish(row.copyWith(
      status: PaymentSuggestionStatus.pending,
      amount: Value(fields.amount),
      isIncome: fields.isIncome,
      title: Value(title),
      merchant: Value(fields.merchant),
      categoryFk: Value(fields.categoryFk),
      // A card's own digits in the message beat the model's guess
      walletFk: Value(walletForCardDigits(fields.accountHint, cardEndings) ??
          fields.walletFk ??
          learnedWallet ??
          defaultWalletPk),
      accountHint: Value(fields.accountHint),
      currency: Value(fields.currency),
      referenceId: Value(reference),
      confidence: Value(fields.confidence),
      // Also flagged when a transaction like it is already in the app (entered by hand)
      possibleDuplicate: possibleDuplicate ||
          await db.hasTransactionLike(
              amount: fields.amount,
              income: fields.isIncome,
              around: row.dateReceived),
      kind: Value(kind),
    ));
    made++;
  }
  if (rejected.isNotEmpty) {
    // Nothing got through: the setup is wrong (model name, address), so no message
    // is blamed. Otherwise the rejected messages are the problem and use an attempt.
    if (answered == 0) throw rejection!;
    for (final row in rejected) await countAttempt(row);
  }
  return made;
}

/// Models often wrap JSON in a code fence or a sentence, so take the outermost object.
Map<String, dynamic> decodeSuggestionReply(String reply) {
  final start = reply.indexOf("{"), end = reply.lastIndexOf("}");
  if (start < 0 || end < start) throw FormatException("no JSON object", reply);
  final decoded = jsonDecode(reply.substring(start, end + 1));
  if (decoded is! Map<String, dynamic>)
    throw FormatException("not a JSON object", reply);
  return decoded;
}

const String suggestionSystemPrompt = """
You read one bank or payment message and report the payment in it.
Reply with one JSON object and nothing else, with these keys:
"is_payment": true only if money actually left or entered one of the user's accounts or cards. A payment received towards the user's own credit card bill counts as true. Offers, reminders, bills that are only due, balance notices, failed or pending payments and requests are false.
"amount": number, always positive.
"currency": three-letter code.
"direction": "expense" if the user paid, "income" if the user received.
"title": a short name for the transaction, usually the shop or person. Never a bank code or a UPI handle suffix (YBL, OKAXIS, PAYTM and the like); if the message names no payee, describe the payment in two or three words.
"merchant": the payee or payer exactly as written in the message.
"category_id": the id of the best matching category from "categories", or null.
"wallet_id": the id of the account from "accounts" that the message points to (bank name, card ending, UPI, cash), or null if unclear.
"account_hint": the words that identify the account, such as the last 4 digits, "UPI" or "card", or null.
"reference_id": the bank reference or UPI reference number, or null.
"kind": "card_bill" if this is a payment towards a credit card bill or card outstanding (seen from the bank account or from the card); "subscription" if the message says the payment repeats (autopay, mandate, standing instruction, subscription or renewal); otherwise "payment".
"confidence": 0 to 1.
Use only ids that appear in the lists. "examples" are choices this user made before: follow them for the same merchant. If "is_payment" is false, the other keys may be left out.""";

/// The text sent to the model for one message. This is everything that leaves the phone.
String suggestionRequest(PaymentSuggestion message, SuggestionContext context) =>
    jsonEncode({
      "message": message.rawText,
      "sender": message.sender,
      "received": message.dateReceived.toIso8601String(),
      "categories": [
        for (final c in context.categories) {"id": c.categoryPk, "name": c.name}
      ],
      "accounts": [
        for (final w in context.wallets)
          {
            "id": w.walletPk,
            "name": w.name,
            "currency": w.currency,
            if (w.walletType == "creditCard") "type": "credit card",
            if (w.cardLast4 != null) "card_ending": w.cardLast4,
          }
      ],
      "examples": [
        for (final e in context.examples)
          {
            "merchant": e.merchant,
            "title": e.title,
            "category_id": e.categoryFk,
            "wallet_id": e.walletFk,
            "account_hint": e.accountHint,
          }
      ],
    });

/// A reader that asks the user's model, one observed turn per message.
SuggestionReader modelSuggestionReader(PecanChatModel model,
        {required List<AiObserver> observers, List<String> secrets = const []}) =>
    (message, context) => observeAiTurn(
          AiTurn(
              feature: "suggestions",
              input: message.rawText,
              secrets: secrets),
          () async => (await model.invoke(PromptValue.chat([
            ChatMessage.system(suggestionSystemPrompt),
            ChatMessage.humanText(suggestionRequest(message, context)),
          ])))
              .output
              .content,
          observers: observers,
          outputOf: (reply) => reply,
        );

bool _reading = false;

/// The app's own entry point: reads waiting messages with the user's AI settings.
/// Throws [AiException] when the AI is off, not set up or not reachable.
Future<int> readWaitingSuggestionsWithAi() async {
  if (!aiFeatureAllowed("suggestions"))
    throw AiException("ai-feature-disabled");
  final config = await loadAiConfig();
  if (!config.isComplete) throw AiException("ai-not-configured");
  if (_reading) return 0;
  _reading = true;
  try {
    return await readWaitingSuggestions(
      database,
      read: modelSuggestionReader(
        PecanChatModel(config: config, temperature: 0),
        observers: await defaultAiObservers(),
        secrets: [config.apiKey],
      ),
      defaultWalletPk: appStateSettings["selectedWalletPk"],
    );
  } finally {
    _reading = false;
  }
}
