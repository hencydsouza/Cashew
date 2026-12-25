import 'dart:convert';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/paymentSuggestionPipeline.dart';
import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aiFinanceFixture.dart';

const _sms =
    "Rs.450.00 debited from A/c XX1234 on 24-12-26 to SWIGGY. UPI Ref No 434312345678.";
const _gpay = "You paid ₹450.00 to Swiggy. UPI transaction successful.";

final _time = DateTime(2026, 12, 24, 13, 42);

PaymentMessage _message(String id, String text,
        {String source = "sms", Duration later = Duration.zero}) =>
    PaymentMessage(
        source: source, id: id, text: text, received: _time.add(later));

String _reply([Map<String, dynamic> changes = const {}]) => jsonEncode({
      "is_payment": true,
      "amount": 450,
      "direction": "expense",
      "title": "Swiggy",
      "merchant": "SWIGGY",
      "category_id": "food",
      "wallet_id": null,
      "account_hint": "1234",
      "confidence": 0.9,
      ...changes,
    });

void main() {
  late FinanceDatabase db;
  Future<List<PaymentSuggestion>> rows(PaymentSuggestionStatus status) =>
      db.getPaymentSuggestions(status: status);
  Future<int> read(SuggestionReader reader) =>
      readWaitingSuggestions(db, read: reader, defaultWalletPk: "bank");

  setUp(() async {
    db = FinanceDatabase(NativeDatabase.memory());
    await insertWallet(db, "bank", "Bank", "inr", 0);
    await insertWallet(db, "card", "Card", "inr", 1);
    await insertCategory(db, "food", "Food", 0);
  });
  tearDown(() => db.close());

  test("only new payment-looking messages are queued", () async {
    expect(await queuePaymentMessage(db, _message("1", _sms)), isTrue);
    expect(await queuePaymentMessage(db, _message("1", _sms)), isFalse);
    expect(
        await queuePaymentMessage(
            db, _message("2", "123456 is your OTP for txn of Rs 450")),
        isFalse);
    final waiting = await rows(PaymentSuggestionStatus.waiting);
    expect(waiting.single.rawText, _sms);
  });

  test("a read message becomes a suggestion and its text is cleared", () async {
    await queuePaymentMessage(db, _message("1", _sms));
    String? sent;
    expect(
        await read((message, context) async {
          sent = suggestionRequest(message, context);
          return "Here you go:\n```json\n" + _reply() + "\n```";
        }),
        1);
    expect(sent, contains('"id":"food"'));
    expect(sent, contains('"id":"bank"'));
    final s = (await rows(PaymentSuggestionStatus.pending)).single;
    expect(s.amount, 450);
    expect(s.categoryFk, "food");
    expect(s.walletFk, "bank"); // no account named: the selected account
    expect(s.referenceId, "434312345678"); // read from the text
    expect(s.rawText, isNull);
  });

  test("a non-payment is closed without a suggestion", () async {
    await queuePaymentMessage(db, _message("1", _sms));
    expect(await read((m, c) async => '{"is_payment": false}'), 0);
    final closed = (await rows(PaymentSuggestionStatus.notPayment)).single;
    expect(closed.rawText, isNull);
  });

  test("the notification and the SMS for one payment make one suggestion",
      () async {
    await queuePaymentMessage(
        db, _message("n1", _gpay, source: "notification"));
    await queuePaymentMessage(
        db, _message("1", _sms, later: const Duration(minutes: 1)));
    var call = 0;
    expect(
        await read((m, c) async =>
            call++ == 0 ? _reply() : _reply({"wallet_id": "card"})),
        1);
    final kept = (await rows(PaymentSuggestionStatus.pending)).single;
    expect(kept.source, "notification");
    expect(kept.walletFk, "card"); // the SMS named the account, the notification did not
    expect(kept.referenceId, "434312345678"); // taken from the SMS
    expect((await rows(PaymentSuggestionStatus.duplicate)).length, 1);
  });

  test("same amount, another payee: both kept, the second one flagged",
      () async {
    await queuePaymentMessage(db, _message("n1", _gpay));
    await queuePaymentMessage(
        db,
        _message("n2", "You paid ₹450.00 to Zomato. UPI transaction successful.",
            later: const Duration(minutes: 1)));
    var call = 0;
    expect(
        await read((m, c) async => call++ == 0
            ? _reply({"account_hint": null})
            : _reply({"merchant": "ZOMATO", "title": "Zomato"})),
        2);
    final pending = await rows(PaymentSuggestionStatus.pending);
    expect(pending.map((s) => s.possibleDuplicate), [true, false]); // newest first
  });

  test("a server error keeps the message waiting with its text", () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await expectLater(
        read((m, c) async => throw const AiException("ai-error-network")),
        throwsA(isA<AiException>()));
    final waiting = (await rows(PaymentSuggestionStatus.waiting)).single;
    expect(waiting.rawText, _sms);
    expect(waiting.attempts, 0);
  });

  test("a message the server rejects is skipped, the next one is still read",
      () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await queuePaymentMessage(
        db,
        _message("2", _sms.replaceAll("434312345678", "999912345678"),
            later: const Duration(hours: 2)));
    var call = 0;
    expect(
        await read((m, c) async => call++ == 0
            ? throw const AiException("ai-request-error")
            : _reply({"amount": 120})),
        1);
    final skipped = (await rows(PaymentSuggestionStatus.waiting)).single;
    expect(skipped.sourceMessageId, "1");
    expect(skipped.attempts, 1);
    expect(skipped.rawText, _sms);
  });

  test("when every request is rejected, no message is blamed", () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await expectLater(
        read((m, c) async => throw const AiException("ai-request-error")),
        throwsA(isA<AiException>()));
    expect((await rows(PaymentSuggestionStatus.waiting)).single.attempts, 0);
  });

  test("an unusable reply is retried, then given up and the text cleared",
      () async {
    await queuePaymentMessage(db, _message("1", _sms));
    for (var i = 0; i < 4; i++) {
      expect(await read((m, c) async => "sorry, no idea"), 0);
    }
    expect((await rows(PaymentSuggestionStatus.waiting)).single.attempts, 4);
    await read((m, c) async => _reply({"amount": "?"}));
    final failed = (await rows(PaymentSuggestionStatus.failed)).single;
    expect(failed.rawText, isNull);
  });

  test("a card bill is marked, and a payment already in the app is flagged",
      () async {
    await insertTx(
        db, "t1", "Swiggy", -450, _time.subtract(const Duration(hours: 3)));
    await queuePaymentMessage(db, _message("1", _sms));
    await queuePaymentMessage(
        db,
        _message("2", _sms.replaceAll("434312345678", "999912345678"),
            later: const Duration(hours: 2)));
    var call = 0;
    await read((m, c) async => call++ == 0
        ? _reply({"kind": "card_bill"})
        : _reply({"amount": 120, "kind": "payment"}));
    final pending = await rows(PaymentSuggestionStatus.pending); // newest first
    expect(pending[1].kind, "cardBill");
    expect(pending[1].possibleDuplicate, isTrue); // 450 is already entered
    expect(pending[0].kind, isNull);
    expect(pending[0].possibleDuplicate, isFalse);
  });

  test("a payee paid monthly before is suggested as a subscription", () async {
    await insertTx(db, "t1", "Netflix", -199,
        _time.subtract(const Duration(days: 61)));
    await insertTx(db, "t2", "netflix", -199,
        _time.subtract(const Duration(days: 30)));
    await insertTx(db, "t3", "Swiggy", -450,
        _time.subtract(const Duration(days: 30)));
    await queuePaymentMessage(db, _message("1", _sms));
    await queuePaymentMessage(
        db,
        _message("2", _sms.replaceAll("434312345678", "999912345678"),
            later: const Duration(hours: 2)));
    var call = 0;
    await read((m, c) async => call++ == 0
        ? _reply({"amount": 199, "title": "Netflix", "merchant": "NETFLIX"})
        : _reply()); // Swiggy: one earlier payment only
    final pending = await rows(PaymentSuggestionStatus.pending); // newest first
    expect(pending[1].kind, "subscription");
    expect(pending[0].kind, isNull);
  });

  test("read again re-queues only undecided suggestions whose message is still there",
      () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await queuePaymentMessage(
        db,
        _message("2", _sms.replaceAll("434312345678", "999912345678"),
            later: const Duration(hours: 2)));
    await read((m, c) async => _reply());
    expect((await rows(PaymentSuggestionStatus.pending)).length, 2);
    expect(
        await requeueSuggestions(db, "sms", {"1": _sms, "9": "not in the list"}),
        1);
    final waiting = (await rows(PaymentSuggestionStatus.waiting)).single;
    expect(waiting.sourceMessageId, "1");
    expect(waiting.rawText, _sms);
    await read((m, c) async => _reply({"kind": "card_bill"}));
    final again = (await rows(PaymentSuggestionStatus.pending))
        .firstWhere((s) => s.sourceMessageId == "1");
    expect(again.kind, "cardBill");
    expect(again.rawText, isNull);
  });

  test("a bad second reading never takes a suggestion away", () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await queuePaymentMessage(
        db,
        _message("2", _sms.replaceAll("434312345678", "999912345678"),
            later: const Duration(hours: 2)));
    await read((m, c) async => _reply());
    final texts = {"1": _sms, "2": _sms.replaceAll("434312345678", "999912345678")};
    expect(await requeueSuggestions(db, "sms", texts), 2);
    var call = 0;
    for (var i = 0; i < 5; i++)
      await read((m, c) async =>
          call++ % 2 == 0 ? "no json here" : jsonEncode({"is_payment": false}));
    final pending = await rows(PaymentSuggestionStatus.pending);
    expect(pending.length, 2);
    expect(pending.every((s) => s.amount == 450 && s.title == "Swiggy"), isTrue);
    expect(await rows(PaymentSuggestionStatus.failed), isEmpty);
    expect(await rows(PaymentSuggestionStatus.notPayment), isEmpty);
    // A message that was given up on can be read again too
    final first = pending.first;
    await db.createOrUpdatePaymentSuggestion(first.copyWith(
        status: PaymentSuggestionStatus.failed, amount: const Value(null)));
    expect(await requeueSuggestions(db, "sms", texts), 2);
  });

  test("adding a suggestion saves the transaction and marks it accepted",
      () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await read((m, c) async => _reply());
    final suggestion = (await rows(PaymentSuggestionStatus.pending)).single;
    final saved = await addSuggestionAsTransaction(db, suggestion,
        categoryFk: "food", walletFk: "bank");
    expect(saved!.amount, -450);
    expect(saved.name, "Swiggy");
    expect(saved.dateCreated, _time);
    final accepted = (await rows(PaymentSuggestionStatus.accepted)).single;
    expect(accepted.transactionFk, saved.transactionPk);
    expect(await rows(PaymentSuggestionStatus.pending), isEmpty);
  });

  test("a card account is picked by its last digits, and a bill becomes a transfer",
      () async {
    await db.into(db.wallets).insert(WalletsCompanion.insert(
        name: "Visa",
        order: 2,
        walletPk: const Value("visa"),
        currency: const Value("inr"),
        walletType: const Value("creditCard"),
        cardLast4: const Value("1234")));
    await queuePaymentMessage(db, _message("1", _sms));
    await read((m, c) async => _reply({"kind": "card_bill"}));
    final bill = (await rows(PaymentSuggestionStatus.pending)).single;
    expect(bill.walletFk, "visa"); // hint "1234" is the card's ending
    final wallets = await db.getAllWallets();
    final transfer = cardBillTransfer(bill, wallets, "bank");
    expect(transfer!.$1.walletPk, "bank");
    expect(transfer.$2.walletPk, "visa");
    // Seen from the bank side, with one card: the same pair
    final fromBank = cardBillTransfer(
        bill.copyWith(walletFk: const Value("bank")), wallets, "card");
    expect(fromBank!.$1.walletPk, "bank");
    expect(fromBank.$2.walletPk, "visa");
    // No card account at all: nothing to transfer to
    expect(
        cardBillTransfer(
            bill.copyWith(walletFk: const Value("bank")),
            wallets.where((w) => w.walletPk != "visa").toList(),
            "bank"),
        isNull);
  });

  test("the account picked before for the same hint is reused", () async {
    await queuePaymentMessage(db, _message("1", _sms));
    await read((m, c) async => _reply());
    final first = (await rows(PaymentSuggestionStatus.pending)).single;
    await db.createOrUpdatePaymentSuggestion(first.copyWith(
        status: PaymentSuggestionStatus.accepted, walletFk: const Value("card")));

    await queuePaymentMessage(
        db,
        _message("2", _sms.replaceAll("434312345678", "999912345678"),
            later: const Duration(hours: 3)));
    List<PaymentSuggestion> examples = [];
    await read((m, c) async {
      examples = c.examples;
      return _reply({"amount": 120});
    });
    expect(examples.single.walletFk, "card");
    expect((await rows(PaymentSuggestionStatus.pending)).single.walletFk, "card");
  });
}
