import 'dart:convert';

import 'package:budget/struct/aiObservers.dart';
import 'package:budget/struct/paymentSuggestions.dart';
import 'package:flutter_test/flutter_test.dart';

const _hdfc =
    "Rs.450.00 debited from A/c XX1234 on 24-12-26 to SWIGGY. UPI Ref No 434312345678. Not you? Call 18002586161";
const _sbi =
    "Dear UPI user A/C X1234 debited by 450.0 on 24Dec26 trf to SWIGGY Refno 434312345678. If not u? call 1800111109. -SBI";

void main() {
  test("payment alerts pass the privacy gate, OTPs, promos and chats do not", () {
    expect(looksLikePayment(_hdfc), isTrue);
    expect(looksLikePayment(_sbi), isTrue); // no currency symbol, but names the account
    expect(
        looksLikePayment(
            "123456 is your OTP for txn of Rs 450 at SWIGGY. Do not share it with anyone."),
        isFalse);
    expect(looksLikePayment("Flat 50% off on your next order! Use code SAVE50"),
        isFalse);
    expect(looksLikePayment("Hey are we still on for dinner?"), isFalse);
  });

  test("one-time codes without the word OTP are dropped too", () {
    for (final text in [
      "482913 is your code for txn of INR 500.00 at AMAZON on HDFC Bank card 1234.",
      "Use 482913 as your passcode for transaction of Rs 2,000 on card ending 4321",
      "Your 3D Secure password for purchase of Rs 999 on card XX4321 is 771204",
      "Your UPI PIN reset code is 5521 for a/c XX9911",
      "Enter MPIN 4411 to approve payment of Rs 50 from a/c XX1",
    ]) expect(looksLikePayment(text), isFalse, reason: text);
  });

  test("the activity log keeps a suggestion request without the message text", () {
    final logged = withoutMessageText([
      {"role": "system", "content": "rules"},
      {
        "role": "user",
        "content": jsonEncode({"message": _hdfc, "sender": "HDFCBK", "categories": []})
      },
    ]);
    final text = jsonEncode(logged);
    expect(text.contains("[not kept]"), isTrue);
    expect(text.contains("HDFCBK"), isTrue);
    expect(text.contains(_hdfc.substring(0, 20)), isFalse);
    expect(chatAppPackages.contains("com.whatsapp"), isTrue);
  });

  test("bank codes and handles are not used as titles", () {
    String clean(String t, {bool income = false}) =>
        cleanSuggestionTitle(t, isIncome: income);
    expect(clean("YBL"), "UPI payment");
    expect(clean("CNRB"), "UPI payment");
    expect(clean("NA", income: true), "UPI credit");
    expect(clean("*9bhs@pty"), "UPI payment");
    expect(clean("LINE@ybl"), "UPI payment");
    expect(clean("muneefkorse@okaxis"), "muneefkorse");
    expect(clean("Swiggy"), "Swiggy");
    expect(clean(""), "UPI payment");
  });

  test("a card is found by the digits in the message", () {
    const cards = {"visa": "1234", "amex": "9911"};
    expect(walletForCardDigits("XX1234", cards), "visa");
    expect(walletForCardDigits("234", cards), "visa");
    expect(walletForCardDigits("upi", cards), isNull);
    expect(walletForCardDigits("5555", cards), isNull);
    expect(walletForCardDigits("1234", {"a": "1234", "b": "1234"}), isNull);
  });

  test("the reference number is read, a phone number is not", () {
    expect(paymentReferenceId(_hdfc), "434312345678");
    expect(paymentReferenceId(_sbi), "434312345678");
    expect(paymentReferenceId("Paid Rs 20. Call 1800111109 for help"), isNull);
  });

  test("two sources for one payment collapse, different payments do not", () {
    final t = DateTime(2026, 12, 24, 13, 42);
    PaymentMatch match({
      double amountB = 450,
      bool isIncomeB = false,
      Duration later = const Duration(minutes: 1),
      String? payeeA = "Swiggy",
      String? payeeB = "SWIGGY LTD",
      String? referenceA,
      String? referenceB,
    }) =>
        matchPayments(
          amountA: 450,
          isIncomeA: false,
          timeA: t,
          payeeA: payeeA,
          referenceA: referenceA,
          amountB: amountB,
          isIncomeB: isIncomeB,
          timeB: t.add(later),
          payeeB: payeeB,
          referenceB: referenceB,
        );

    expect(match(), PaymentMatch.same);
    expect(match(payeeB: null), PaymentMatch.same);
    expect(match(payeeB: "Zomato"), PaymentMatch.possibleDuplicate);
    expect(match(amountB: 451), PaymentMatch.different);
    expect(match(isIncomeB: true), PaymentMatch.different);
    expect(match(later: const Duration(minutes: 6)), PaymentMatch.different);
    expect(match(referenceA: "1", referenceB: "1", amountB: 9), PaymentMatch.same);
    expect(match(referenceA: "1", referenceB: "2"), PaymentMatch.different);
    expect(match(referenceA: "1"), PaymentMatch.same); // only one side has a reference
  });

  test("evenly spaced payments are a subscription, others are not", () {
    final d = DateTime(2026, 12, 24);
    List<DateTime> every(int days, int times) =>
        [for (var i = 0; i < times; i++) d.subtract(Duration(days: days * i))];
    expect(recurringPeriod(every(30, 3)), "month");
    expect(recurringPeriod(every(7, 4)), "week");
    expect(recurringPeriod(every(365, 3)), "year");
    expect(recurringPeriod(every(30, 2)), isNull); // two payments prove nothing
    expect(recurringPeriod([d, d.subtract(const Duration(days: 30)), d.subtract(const Duration(days: 45))]), isNull);
    expect(recurringPeriod(every(12, 4)), isNull);
  });

  group("model reply", () {
    Map<String, dynamic> reply([Map<String, dynamic> changes = const {}]) => {
          "is_payment": true,
          "amount": "1,234.50",
          "direction": "expense",
          "title": "Swiggy",
          "merchant": "SWIGGY",
          "category_id": "food",
          "wallet_id": "hdfc",
          "confidence": 0.9,
          ...changes,
        };
    SuggestionFields parse(Map<String, dynamic> json) => parseSuggestionReply(
        json,
        categoryPks: {"food"},
        walletPks: {"hdfc"});

    test("a good reply can be added in one tap", () {
      final s = parse(reply());
      expect(s.amount, 1234.5);
      expect(s.isIncome, isFalse);
      expect(s.categoryFk, "food");
      expect(s.walletFk, "hdfc");
      expect(s.canAddDirectly, isTrue);
      expect(s.needsCheck, isFalse);
      expect(s.isCardBill, isFalse);
      expect(parse(reply({"kind": "card_bill"})).isCardBill, isTrue);
      expect(parse(reply({"kind": "subscription"})).isRecurring, isTrue);
      expect(parse(reply({"account_hint": "A/c XX1234"})).accountHint, "1234");
      expect(parse(reply({"account_hint": "UPI"})).accountHint, "upi");
    });

    test("an unknown category or wallet is dropped, not trusted", () {
      final s = parse(reply({"category_id": "made-up", "wallet_id": "nope"}));
      expect(s.categoryFk, isNull);
      expect(s.walletFk, isNull);
      expect(s.canAddDirectly, isFalse);
    });

    test("low confidence asks for a check, not-a-payment is a final answer", () {
      expect(parse(reply({"confidence": 0.3})).needsCheck, isTrue);
      expect(parse({"is_payment": false}).isPayment, isFalse);
    });

    test("a payment without a usable amount or direction fails", () {
      expect(() => parse(reply({"amount": "n/a"})), throwsFormatException);
      expect(() => parse(reply({"amount": 0})), throwsFormatException);
      expect(() => parse(reply({"direction": "maybe"})), throwsFormatException);
    });
  });
}
