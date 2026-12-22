import 'package:budget/struct/settings.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

// The API key lives only in Android secure storage. It is never put in
// appStateSettings, because settings are copied into the database and uploaded in Drive backups.
const _AI_API_KEY_NAME = "aiApiKey";
const _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true));

// Feature name -> the settings key that switches it on.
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
  bool get isComplete =>
      normalizedBaseUrl.isNotEmpty && model.trim().isNotEmpty;
}

Future<String> _readSecret(String name) async {
  try {
    return await _secureStorage.read(key: name) ?? "";
  } catch (e) {
    print("Error reading $name: " + e.toString());
    return "";
  }
}

Future<void> _writeSecret(String name, String value) async {
  try {
    if (value.trim().isEmpty) {
      await _secureStorage.delete(key: name);
    } else {
      await _secureStorage.write(key: name, value: value.trim());
    }
  } catch (e) {
    print("Error saving $name: " + e.toString());
  }
}

Future<String> readAiApiKey() => _readSecret(_AI_API_KEY_NAME);
Future<void> writeAiApiKey(String key) => _writeSecret(_AI_API_KEY_NAME, key);

// Tracing sends the content of chats to a Langfuse server, so it is opt-in (off by default).
// The server address and the public key are ordinary settings; the secret key is a secret.
const _AI_TRACING_SECRET_NAME = "aiTracingSecretKey";
Future<String> readAiTracingSecret() => _readSecret(_AI_TRACING_SECRET_NAME);
Future<void> writeAiTracingSecret(String key) =>
    _writeSecret(_AI_TRACING_SECRET_NAME, key);

class LangfuseConfig {
  final String host;
  final String publicKey;
  final String secretKey;
  // Optional. Langfuse v4 identifies the project by id and takes the secret as a Bearer token;
  // older and self-hosted versions take Basic public:secret.
  final String projectId;
  const LangfuseConfig({
    required this.host,
    required this.publicKey,
    required this.secretKey,
    this.projectId = "",
  });
  String get normalizedHost => host.trim().replaceAll(RegExp(r'/+$'), "");
  bool get isComplete =>
      normalizedHost.isNotEmpty &&
      secretKey.trim().isNotEmpty &&
      (projectId.trim().isNotEmpty || publicKey.trim().isNotEmpty);
}

Future<LangfuseConfig> loadLangfuseConfig() async => LangfuseConfig(
      host: appStateSettings["aiTracingHost"] ?? "",
      publicKey: appStateSettings["aiTracingPublicKey"] ?? "",
      projectId: appStateSettings["aiTracingProjectId"] ?? "",
      secretKey: await readAiTracingSecret(),
    );

bool get aiTracingEnabled => appStateSettings["aiTracingEnabled"] == true;

// Tools the user switched off in the tool catalog (by name).
bool aiToolEnabled(String name) =>
    !(List<String>.from(appStateSettings["aiDisabledTools"] ?? const []))
        .contains(name);

Future<AiConfig> loadAiConfig() async {
  return AiConfig(
    baseUrl: appStateSettings["aiBaseUrl"] ?? "",
    model: appStateSettings["aiModel"] ?? "",
    apiKey: await readAiApiKey(),
  );
}

// Master switch first, then the per-feature switch. "test" is the user tapping Test
// connection in the AI settings, so it works before AI is switched on (it sends one
// short fixed message and is the only way to check the address, model and key).
bool aiFeatureAllowed(String feature) {
  if (feature == "test") return true;
  if (appStateSettings["aiEnabled"] != true) return false;
  final switchKey = _aiFeatureSwitches[feature];
  if (switchKey == null) return true;
  return appStateSettings[switchKey] == true;
}
