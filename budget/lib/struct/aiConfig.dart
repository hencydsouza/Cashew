import 'package:budget/struct/settings.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// The API key lives only in Android secure storage. It is never put in
// appStateSettings, because settings are copied into the database and uploaded in Drive backups.
const _AI_API_KEY_NAME = "aiApiKey";
const _secureStorage =
    FlutterSecureStorage(aOptions: AndroidOptions(encryptedSharedPreferences: true));

// Feature name -> the settings key that switches it on. "test" (the settings
// screen's connection test) is allowed whenever AI itself is on.
const Map<String, String> _aiFeatureSwitches = {
  "suggestions": "aiAllowSuggestions",
  "chat": "aiAllowChat",
};

class AiConfig {
  final String baseUrl;
  final String model;
  final String apiKey;

  const AiConfig({
    required this.baseUrl,
    required this.model,
    required this.apiKey,
  });

  // Base URL without trailing slashes, ready to append "/chat/completions".
  String get normalizedBaseUrl => baseUrl.trim().replaceAll(RegExp(r'/+$'), "");
  bool get isComplete => normalizedBaseUrl.isNotEmpty && model.trim().isNotEmpty;
}

Future<String> readAiApiKey() async {
  try {
    return await _secureStorage.read(key: _AI_API_KEY_NAME) ?? "";
  } catch (e) {
    print("Error reading AI API key: " + e.toString());
    return "";
  }
}

Future<void> writeAiApiKey(String key) async {
  try {
    if (key.trim().isEmpty) {
      await _secureStorage.delete(key: _AI_API_KEY_NAME);
    } else {
      await _secureStorage.write(key: _AI_API_KEY_NAME, value: key.trim());
    }
  } catch (e) {
    print("Error saving AI API key: " + e.toString());
  }
}

Future<AiConfig> loadAiConfig() async {
  return AiConfig(
    baseUrl: appStateSettings["aiBaseUrl"] ?? "",
    model: appStateSettings["aiModel"] ?? "",
    apiKey: await readAiApiKey(),
  );
}

// Master switch first, then the per-feature switch.
bool aiFeatureAllowed(String feature) {
  if (appStateSettings["aiEnabled"] != true) return false;
  final switchKey = _aiFeatureSwitches[feature];
  if (switchKey == null) return true;
  return appStateSettings[switchKey] == true;
}
