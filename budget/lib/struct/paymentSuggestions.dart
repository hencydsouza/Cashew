/// Pure rules for AI payment suggestions: which messages may be sent to the model, how
/// two messages are recognised as one payment, and how the model's answer is checked.
/// No Flutter, database or network imports, so everything here is unit-tested directly.

final RegExp _secretWords = RegExp(
    r"\b(otp|one[- ]time|code|passcode|password|m?pin|tpin|cvv|(do not|don'?t|never) share)\b",
    caseSensitive: false);
final RegExp _paymentWords = RegExp(
    r"\b(debited|credited|paid|spent|received|sent|withdrawn|purchase|payment|txn|transaction|upi)\b",
    caseSensitive: false);
final RegExp _moneyOrAccount = RegExp(
    r"(₹|\b(rs|inr)\.?\s*[0-9]|\b(a/c|acct|account|card)\b)",
    caseSensitive: false);
final RegExp _reference = RegExp(
    r"\b(?:upi\s*)?(?:ref(?:erence)?|utr|rrn)\s*(?:no|num|number|id)?\.?\s*[:#-]?\s*([0-9]{9,18})\b",
    caseSensitive: false);

/// Chat apps: their notifications are other people's words, so they are never read.
const Set<String> chatAppPackages = {
  "com.whatsapp",
  "com.whatsapp.w4b",
  "org.telegram.messenger",
  "org.thoughtcrime.securesms",
  "com.facebook.orca",
  "com.instagram.android",
  "com.snapchat.android",
  "com.discord",
  "com.Slack",
  "com.microsoft.teams",
};

/// The privacy gate: only messages that pass may leave the phone. Anything that
/// mentions an OTP or "do not share" is dropped, even when it also names an amount.
bool looksLikePayment(String text) =>
    !_secretWords.hasMatch(text) &&
    _paymentWords.hasMatch(text) &&
    _moneyOrAccount.hasMatch(text);

/// The bank's reference number (UPI ref, UTR, RRN) when the text has one. It is the
/// main key for recognising the same payment arriving from two sources.
String? paymentReferenceId(String text) =>
    _reference.firstMatch(text)?.group(1);

enum PaymentMatch { different, possibleDuplicate, same }

final RegExp _bankCode = RegExp(
    r"^(ybl|ibl|axl|apl|okaxis|okhdfcbank|okicici|oksbi|okbizaxis?|ptys?|cnrb|na|n/a|upi)$",
    caseSensitive: false);

/// Models sometimes use a bank code or a UPI handle as the title. The name part of a
/// handle is kept when it reads like a name; a bare code, a masked handle or a short
/// random one becomes a plain "UPI payment" or "UPI credit".
String cleanSuggestionTitle(String title, {required bool isIncome}) {
  var name = title.trim();
  final at = name.indexOf("@");
  final masked = name.startsWith("*");
  if (at >= 0) name = name.substring(0, at);
  name = name.replaceAll(RegExp(r"^[*.\s]+"), "").trim();
  final unusable = name.isEmpty ||
      masked ||
      (at >= 0 && name.length < 6) ||
      _bankCode.hasMatch(name) ||
      !RegExp(r"[A-Za-z]{2}").hasMatch(name);
  return unusable ? (isIncome ? "UPI credit" : "UPI payment") : name;
}

/// The account whose card ends with the digits in [accountHint], when exactly one does.
/// [cardEndings] is account id to the card's last digits.
String? walletForCardDigits(
    String? accountHint, Map<String, String> cardEndings) {
  final digits = (accountHint ?? "").replaceAll(RegExp(r"[^0-9]"), "");
  if (digits.length < 3) return null;
  final matches = [
    for (final card in cardEndings.entries)
      if (card.value.length >= 3 &&
          (digits.endsWith(card.value) || card.value.endsWith(digits)))
        card.key
  ];
  return matches.length == 1 ? matches.single : null;
}

/// "week", "month" or "year" when the payments on [dates] (any order, at least three)
/// are spaced like a subscription, otherwise null. Only the last six are looked at.
String? recurringPeriod(List<DateTime> dates) {
  if (dates.length < 3) return null;
  final sorted = [...dates]..sort();
  final recent = sorted.sublist(sorted.length > 6 ? sorted.length - 6 : 0);
  final gaps = [
    for (var i = 1; i < recent.length; i++)
      recent[i].difference(recent[i - 1]).inHours / 24
  ];
  const bands = {"week": [6, 8], "month": [27, 34], "year": [358, 372]};
  for (final band in bands.entries) {
    if (gaps.every((gap) => gap >= band.value[0] && gap <= band.value[1]))
      return band.key;
  }
  return null;
}

/// Compares two payments. [amount] is always positive; direction is [isIncome].
PaymentMatch matchPayments({
  required double amountA,
  required bool isIncomeA,
  required DateTime timeA,
  String? payeeA,
  String? referenceA,
  required double amountB,
  required bool isIncomeB,
  required DateTime timeB,
  String? payeeB,
  String? referenceB,
}) {
  if (referenceA != null && referenceB != null) {
    return referenceA == referenceB
        ? PaymentMatch.same
        : PaymentMatch.different;
  }
  if ((amountA - amountB).abs() > 0.005 || isIncomeA != isIncomeB) {
    return PaymentMatch.different;
  }
  if (timeA.difference(timeB).abs() > const Duration(minutes: 5)) {
    return PaymentMatch.different;
  }
  final a = _plain(payeeA), b = _plain(payeeB);
  final clearlyDiffer =
      a.isNotEmpty && b.isNotEmpty && !a.contains(b) && !b.contains(a);
  return clearlyDiffer ? PaymentMatch.possibleDuplicate : PaymentMatch.same;
}

String _plain(String? s) =>
    (s ?? "").toLowerCase().replaceAll(RegExp(r"[^a-z0-9]"), "");

/// The model's answer for one message, after checking it against the user's own lists.
class SuggestionFields {
  const SuggestionFields({
    required this.isPayment,
    this.amount = 0,
    this.isIncome = false,
    this.title = "",
    this.merchant,
    this.categoryFk,
    this.walletFk,
    this.accountHint,
    this.currency,
    this.date,
    this.referenceId,
    this.confidence = 0,
    this.isCardBill = false,
    this.isRecurring = false,
  });

  final bool isPayment;
  final double amount; // always positive
  final bool isIncome;
  final String title;
  final String? merchant;
  final String? categoryFk; // null when the model named a category the user does not have
  final String? walletFk;
  final String? accountHint;
  final String? currency;
  final DateTime? date;
  final String? referenceId;
  final double confidence;

  /// A payment towards a credit card bill: usually a transfer, not new spending.
  final bool isCardBill;

  /// The message says this payment repeats (autopay, mandate, renewal).
  final bool isRecurring;

  bool get needsCheck => confidence < 0.6;

  /// One-tap Add is only offered when nothing has to be filled in by hand.
  bool get canAddDirectly => isPayment && amount > 0 && categoryFk != null;
}

// Models write the same account as "XX1234", "A/c XX1234" or "ending 1234". Keeping only
// the digits makes the hint match the next message about that account.
String? _accountHint(String? raw) {
  if (raw == null) return null;
  final digits = raw.replaceAll(RegExp(r"[^0-9]"), "");
  return digits.length >= 3 ? digits : raw.toLowerCase();
}

/// Reads the model's JSON. Throws [FormatException] when a payment has no usable amount
/// or direction, so the caller can mark the message failed and retry it.
SuggestionFields parseSuggestionReply(
  Map<String, dynamic> json, {
  required Set<String> categoryPks,
  required Set<String> walletPks,
}) {
  if (json["is_payment"] != true) return const SuggestionFields(isPayment: false);

  final amount = double.tryParse(
      json["amount"].toString().replaceAll(RegExp(r"[^0-9.]"), ""));
  if (amount == null || amount <= 0) {
    throw FormatException("amount", json["amount"]);
  }
  final direction = json["direction"];
  if (direction != "expense" && direction != "income") {
    throw FormatException("direction", direction);
  }
  String? text(String key) {
    final value = json[key]?.toString().trim() ?? "";
    return value.isEmpty ? null : value;
  }

  final category = text("category_id");
  final wallet = text("wallet_id");
  final confidence = double.tryParse(json["confidence"].toString()) ?? 0;
  return SuggestionFields(
    isPayment: true,
    amount: amount,
    isIncome: direction == "income",
    title: text("title") ?? text("merchant") ?? "",
    merchant: text("merchant"),
    categoryFk: categoryPks.contains(category) ? category : null,
    walletFk: walletPks.contains(wallet) ? wallet : null,
    accountHint: _accountHint(text("account_hint")),
    currency: text("currency"),
    date: DateTime.tryParse(text("date") ?? ""),
    referenceId: text("reference_id"),
    confidence: confidence.clamp(0, 1).toDouble(),
    isCardBill: json["kind"] == "card_bill",
    isRecurring: json["kind"] == "subscription",
  );
}
