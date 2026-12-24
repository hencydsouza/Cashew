import 'dart:io';

import 'package:budget/database/tables.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiModel.dart';
import 'package:budget/struct/paymentSuggestionPipeline.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'aiFinanceFixture.dart';

// Payment suggestions against a REAL model. Skipped unless these are set:
//   PECAN_LIVE_AI_URL   e.g. https://generativelanguage.googleapis.com/v1beta/openai
//   free_llm_api_key    the key (never printed)
//   PECAN_LIVE_AI_MODEL optional, default "auto"
// Run: PECAN_LIVE_AI_URL=... flutter test test/paymentSuggestions_live_test.dart
//
// The messages are made up. Checks are what must hold for any model: amounts, direction,
// only ids from the lists, the offer is not a payment, two sources make one suggestion.

final _url = Platform.environment["PECAN_LIVE_AI_URL"];
final _time = DateTime(2026, 12, 24, 13, 42);

void main() {
  test("a real model turns bank messages into suggestions", () async {
    final db = FinanceDatabase(NativeDatabase.memory());
    await insertWallet(db, "bank", "HDFC Bank", "inr", 0);
    await insertWallet(db, "cash", "Cash", "inr", 1);
    await insertCategory(db, "food", "Food", 0);
    await insertCategory(db, "salary", "Salary", 1);
    await insertCategory(db, "shopping", "Shopping", 2);

    Future<void> queue(String id, String source, String text, int minutes) async =>
        expect(
            await queuePaymentMessage(
                db,
                PaymentMessage(
                    source: source,
                    id: id,
                    text: text,
                    sender: source == "sms" ? "VM-HDFCBK" : "com.google.android.apps.nbu.paisa.user",
                    received: _time.add(Duration(minutes: minutes)))),
            isTrue,
            reason: id);
    await queue("n1", "notification",
        "You paid ₹450.00 to Swiggy\nUPI transaction successful", 0);
    await queue("s1", "sms",
        "Rs.450.00 debited from HDFC Bank A/c XX1234 on 24-12-26 to SWIGGY. UPI Ref No 434312345678. Not you? Call 18002586161", 1);
    await queue("s2", "sms",
        "Rs.50000.00 credited to HDFC Bank A/c XX1234 on 24-12-26 by ACME CORP SALARY. Avl bal Rs.61250.10", 30);
    await queue("s3", "sms",
        "Get Rs 100 cashback on your next payment of Rs 499 or more at Zepto. Offer valid till 31 Dec. T&C apply", 60);

    await queue("s4", "sms",
        "Payment of Rs.12000.00 received towards your HDFC Bank Credit Card ending 5678 on 24-12-26. Thank you.", 90);
    await queue("s5", "sms",
        "Rs.199.00 debited from HDFC Bank A/c XX1234 on 24-12-26 towards UPI AutoPay mandate for NETFLIX. Ref No 434399998888", 120);

    final made = await readWaitingSuggestions(
      db,
      read: (message, context) async {
        final reply = await modelSuggestionReader(
          PecanChatModel(
              config: AiConfig(
                  baseUrl: _url!,
                  model: Platform.environment["PECAN_LIVE_AI_MODEL"] ?? "auto",
                  apiKey: Platform.environment["free_llm_api_key"] ?? ""),
              temperature: 0),
          observers: const [],
        )(message, context);
        // ignore: avoid_print
        print("\n${message.sourceMessageId}: $reply\n");
        return reply;
      },
      defaultWalletPk: "cash",
    );

    final pending =
        await db.getPaymentSuggestions(status: PaymentSuggestionStatus.pending);
    for (final s in pending) {
      // ignore: avoid_print
      print("SUGGESTION ${s.sourceMessageId}: ${s.isIncome ? "+" : "-"}${s.amount} "
          "'${s.title}' cat=${s.categoryFk} wallet=${s.walletFk} hint=${s.accountHint} "
          "ref=${s.referenceId} conf=${s.confidence} dup=${s.possibleDuplicate} kind=${s.kind}");
    }
    expect(made, 4);
    expect(pending.singleWhere((s) => s.amount == 199).kind, "subscription");
    final bill = pending.singleWhere((s) => s.amount == 12000);
    expect(bill.kind, "cardBill");
    expect(pending.where((s) => s.kind == null).length, 2);
    final swiggy = pending.singleWhere((s) => s.amount == 450);
    expect(swiggy.isIncome, isFalse);
    expect(swiggy.categoryFk, "food");
    expect(swiggy.referenceId, "434312345678");
    expect(swiggy.walletFk, "bank"); // from the SMS, not the notification's fallback
    final salary = pending.singleWhere((s) => s.amount == 50000);
    expect(salary.isIncome, isTrue);
    expect(salary.categoryFk, "salary");
    expect(salary.walletFk, "bank");
    expect(
        (await db.getPaymentSuggestions(
                status: PaymentSuggestionStatus.duplicate))
            .length,
        1);
    expect(
        (await db.getPaymentSuggestions(
                status: PaymentSuggestionStatus.notPayment))
            .single
            .sourceMessageId,
        "s3");
    expect(
        await db.getPaymentSuggestions(status: PaymentSuggestionStatus.waiting),
        isEmpty);
    await db.close();
  }, skip: _url == null ? "set PECAN_LIVE_AI_URL to run" : false,
      timeout: const Timeout(Duration(minutes: 3)));
}
