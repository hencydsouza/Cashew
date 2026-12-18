import 'package:budget/struct/settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:budget/colors.dart';
import 'package:budget/functions.dart';

// Launcher icon variants shipped as Android activity-aliases (see AndroidManifest + MainActivity.kt).
// name -> hue. `slate` is the fallback for low-saturation accents.
const Map<String, double> _launcherIconHues = {
  "terracotta": 10,
  "orange": 28,
  "olive": 75,
  "green": 145,
  "teal": 180,
  "sky": 200,
  "blue": 217,
  "indigo": 238,
  "violet": 268,
  "magenta": 310,
  "rose": 340,
  "red": 358,
};

const MethodChannel _channel = MethodChannel("pecan/launcher_icon");
String? _lastApplied;

String launcherIconForColor(Color color) {
  final hsl = HSLColor.fromColor(color);
  if (hsl.saturation < 0.18) return "slate";
  String best = "terracotta";
  double bestDistance = 999;
  _launcherIconHues.forEach((name, hue) {
    double d = (hsl.hue - hue).abs();
    if (d > 180) d = 360 - d;
    if (d < bestDistance) {
      bestDistance = d;
      best = name;
    }
  });
  return best;
}

/// Switches the launcher icon to the variant nearest the app accent color. Android only.
/// The OS alias state is the source of truth (not a saved setting, which backups could restore out of sync),
/// so this runs once per process and MainActivity only toggles aliases that actually differ.
Future<void> syncLauncherIcon() async {
  if (getPlatform(ignoreEmulation: true) != PlatformOS.isAndroid) return;
  try {
    final String? hex = appStateSettings["accentColor"];
    if (hex == null) return;
    final name = launcherIconForColor(HexColor(hex));
    if (name == _lastApplied) return;
    _lastApplied = name;
    await _channel.invokeMethod("setIcon", {"name": name});
    print("[launcher icon] $name");
  } catch (e) {
    print("[launcher icon] failed: " + e.toString());
  }
}
