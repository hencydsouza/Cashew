import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() => appStateSettings = {});

  test("everything is off by default", () {
    expect(aiFeatureAllowed("chat"), false);
    expect(aiFeatureAllowed("suggestions"), false);
  });

  test("a feature needs the master switch and its own switch", () {
    appStateSettings = {"aiEnabled": true};
    expect(aiFeatureAllowed("chat"), false);
    appStateSettings = {"aiAllowChat": true};
    expect(aiFeatureAllowed("chat"), false); // master switch off
    appStateSettings = {"aiEnabled": true, "aiAllowChat": true};
    expect(aiFeatureAllowed("chat"), true);
    expect(aiFeatureAllowed("suggestions"),
        false); // a different feature stays off
  });

  test("Test connection works before AI is switched on", () {
    expect(aiFeatureAllowed("test"), true);
  });

  test(
      "an address is normalised and a config is complete only with url and model",
      () {
    const config = AiConfig(
        baseUrl: " https://example.test/v1// ", model: "m", apiKey: "");
    expect(config.normalizedBaseUrl, "https://example.test/v1");
    expect(config.isComplete, true);
    expect(
        const AiConfig(baseUrl: "", model: "m", apiKey: "k").isComplete, false);
    expect(
        const AiConfig(baseUrl: "https://x", model: " ", apiKey: "k")
            .isComplete,
        false);
  });
}
