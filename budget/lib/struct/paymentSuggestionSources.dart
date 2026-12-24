import 'package:another_telephony/telephony.dart';
import 'package:budget/functions.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/paymentSuggestionPipeline.dart';
import 'package:budget/struct/paymentSuggestions.dart';
import 'package:budget/struct/settings.dart';
import 'package:notification_listener_service/notification_event.dart';

// How far back the first SMS scan looks.
const int SMS_BACKFILL_DAYS = 30;
const Duration _SCAN_COOLDOWN = Duration(minutes: 2);

/// Why the last read failed (AI off, not set up, server down), for the inbox to show.
Object? paymentSuggestionsError;
DateTime? _lastScan;

Future<bool> requestSmsPermission() async {
  try {
    return await Telephony.instance.requestSmsPermissions ?? false;
  } catch (e) {
    print("Error requesting SMS permission: " + e.toString());
    return false;
  }
}

/// Catch-up: queues SMS that arrived since the last scan, then lets the AI read what
/// is waiting. Runs on app start and resume; [force] skips the cooldown.
Future<void> scanForPaymentSuggestions({bool force = false}) async {
  if (getPlatform(ignoreEmulation: true) != PlatformOS.isAndroid) return;
  if (!aiFeatureAllowed("suggestions")) return;
  final now = DateTime.now();
  if (!force &&
      _lastScan != null &&
      now.difference(_lastScan!) < _SCAN_COOLDOWN) return;
  _lastScan = now;
  try {
    await _queueNewSms(now);
  } catch (e) {
    // No SMS permission ends up here: notifications still work.
    print("Error reading SMS for payment suggestions: " + e.toString());
  }
  await readPaymentSuggestionsNow();
}

Future<void> readPaymentSuggestionsNow() async {
  try {
    await readWaitingSuggestionsWithAi();
    paymentSuggestionsError = null;
  } catch (e) {
    print("Error reading payment suggestions: " + e.toString());
    paymentSuggestionsError = e;
  }
}

Future<void> _queueNewSms(DateTime now) async {
  final int stored = appStateSettings["paymentSuggestionsSmsLastScan"] ?? 0;
  final int since = stored > 0
      ? stored
      : now
          .subtract(const Duration(days: SMS_BACKFILL_DAYS))
          .millisecondsSinceEpoch;
  final messages = await Telephony.instance.getInboxSms(
    columns: [SmsColumn.ID, SmsColumn.ADDRESS, SmsColumn.BODY, SmsColumn.DATE],
    filter: SmsFilter.where(SmsColumn.DATE).greaterThan(since.toString()),
  );
  int newest = since;
  for (final sms in messages) {
    final int date = sms.date ?? now.millisecondsSinceEpoch;
    if (date > newest) newest = date;
    await queuePaymentMessage(
        database,
        PaymentMessage(
          source: "sms",
          id: "${sms.id}-$date",
          sender: sms.address,
          text: sms.body ?? "",
          received: DateTime.fromMillisecondsSinceEpoch(date),
        ));
  }
  if (newest != stored)
    await updateSettings("paymentSuggestionsSmsLastScan", newest,
        updateGlobalState: false);
}

/// Called for every notification the listener delivers (only while the app is alive).
Future<void> queueNotificationForSuggestions(
    ServiceNotificationEvent event) async {
  if (!aiFeatureAllowed("suggestions") ||
      event.hasRemoved == true ||
      chatAppPackages.contains(event.packageName)) return;
  final text = [event.title, event.content]
      .where((part) => part != null && part.isNotEmpty)
      .join("\n");
  final now = DateTime.now();
  try {
    // Apps re-post the same notification, so the id is its text within a 10 minute window.
    final queued = await queuePaymentMessage(
        database,
        PaymentMessage(
          source: "notification",
          id: "${event.packageName}:${text.hashCode}:${now.millisecondsSinceEpoch ~/ 600000}",
          sender: event.packageName,
          text: text,
          received: now,
        ));
    if (queued) await readPaymentSuggestionsNow();
  } catch (e) {
    print("Error queueing notification for payment suggestions: " +
        e.toString());
  }
}
