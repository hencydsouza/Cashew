import 'package:easy_localization/easy_localization.dart';

// `key` is a translation key (shown with .tr() where the error is displayed),
// `detail` is the server's own message when there is one.
class AiException implements Exception {
  final String key;
  final String? detail;
  const AiException(this.key, [this.detail]);
  @override
  String toString() => detail == null ? key : "$key: $detail";
}

// Text to show the user for any error from the AI layer.
String aiErrorMessage(Object error) => error is AiException
    ? error.key.tr() + (error.detail == null ? "" : "\n" + error.detail!)
    : error.toString();
