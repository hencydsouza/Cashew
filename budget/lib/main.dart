import 'dart:async';
import 'package:budget/functions.dart';
import 'package:budget/pages/accountsPage.dart';
import 'package:budget/pages/autoTransactionsPageEmail.dart';
import 'package:budget/struct/currencyFunctions.dart';
import 'package:budget/struct/iconObjects.dart';
import 'package:budget/struct/keyboardIntents.dart';
import 'package:budget/struct/logging.dart';
import 'package:budget/struct/launcherIcon.dart';
import 'package:budget/widgets/fadeIn.dart';
import 'package:budget/struct/languageMap.dart';
import 'package:budget/struct/initializeBiometrics.dart';
import 'package:budget/widgets/util/appLinks.dart';
import 'package:budget/widgets/util/onAppResume.dart';
import 'package:budget/widgets/util/watchForDayChange.dart';
import 'package:budget/widgets/watchAllWallets.dart';
import 'package:budget/database/tables.dart';
import 'package:budget/struct/databaseGlobal.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/struct/paymentSuggestionSources.dart';
import 'package:budget/struct/notificationsGlobal.dart';
import 'package:budget/widgets/navigationSidebar.dart';
import 'package:budget/widgets/globalLoadingProgress.dart';
import 'package:budget/struct/scrollBehaviorOverride.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/struct/initializeNotifications.dart';
import 'package:budget/widgets/navigationFramework.dart';
import 'package:budget/widgets/restartApp.dart';
import 'package:budget/struct/customDelayedCurve.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:budget/colors.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:device_preview/device_preview.dart';
import 'package:timezone/data/latest_all.dart' as tz;
import 'package:timezone/timezone.dart' as tz;
import 'package:flutter_timezone/flutter_timezone.dart';
import 'firebase_options.dart';
import 'package:easy_localization/easy_localization.dart';

// Requires hot restart when changed
bool enableDevicePreview = false && kDebugMode;
bool allowDebugFlags = true || kIsWeb;
bool allowDangerousDebugFlags = kDebugMode;

// Startup tracing: every step logs start/finish + duration (prints reach `adb logcat -s flutter`),
// warns if a step is still pending after 8s, and a failure shows on screen instead of a silent splash.
Future<T> _trace<T>(String step, Future<T> Function() run) async {
  final sw = Stopwatch()..start();
  print("[startup] $step: start");
  final watchdog = Timer(Duration(seconds: 8),
      () => print("[startup] $step: STILL PENDING after 8s (possible hang)"));
  try {
    final result = await run();
    print("[startup] $step: ok (${sw.elapsedMilliseconds}ms)");
    return result;
  } catch (e, st) {
    print("[startup] $step: FAILED after ${sw.elapsedMilliseconds}ms: $e\n$st");
    throw StartupFailure(step, e, st);
  } finally {
    watchdog.cancel();
  }
}

class StartupFailure implements Exception {
  final String step;
  final Object error;
  final StackTrace stack;
  StartupFailure(this.step, this.error, this.stack);
}

void main() async {
  captureLogs(() async {
    try {
      WidgetsFlutterBinding.ensureInitialized();
      await _trace(
          "Firebase.initializeApp",
          () => Firebase.initializeApp(
                options: DefaultFirebaseOptions.currentPlatform,
              ));
      await _trace("EasyLocalization.ensureInitialized",
          () => EasyLocalization.ensureInitialized());
      sharedPreferences = await _trace(
          "SharedPreferences", () => SharedPreferences.getInstance());
      database = await _trace("constructDb", () => constructDb('db'));
      notificationPayload = await _trace(
          "initializeNotifications", () => initializeNotifications());
      entireAppLoaded = false;
      await _trace("loadCurrencyJSON", () => loadCurrencyJSON());
      await _trace("loadLanguageNamesJSON", () => loadLanguageNamesJSON());
      await _trace("initializeSettings", () => initializeSettings());
      tz.initializeTimeZones();
      final String? locationName = await _trace(
          "FlutterTimezone", () => FlutterTimezone.getLocalTimezone());
      tz.setLocalLocation(tz.getLocation(locationName ?? "America/New_York"));
      iconObjects.sort((a, b) => (a.mostLikelyCategoryName ?? a.icon)
          .compareTo((b.mostLikelyCategoryName ?? b.icon)));
      setHighRefreshRate();
      print("[startup] runApp");
      runApp(
        DevicePreview(
          enabled: enableDevicePreview,
          builder: (context) => InitializeLocalizations(
            child: RestartApp(
              child: InitializeApp(key: appStateKey),
            ),
          ),
        ),
      );
    } catch (e, st) {
      runApp(StartupErrorScreen(e, st));
    }
  });
}

// Deliberately plain Material (no PageFramework/TextFont): this runs when startup failed, before settings,
// theme or localization exist, so the house widgets that depend on them cannot be used.
class StartupErrorScreen extends StatelessWidget {
  final Object error;
  final StackTrace stack;
  const StartupErrorScreen(this.error, this.stack, {super.key});

  @override
  Widget build(BuildContext context) {
    final failure = error is StartupFailure ? error as StartupFailure : null;
    final text = "Startup failed at: ${failure?.step ?? "unknown"}\n\n"
        "${failure?.error ?? error}\n\n${failure?.stack ?? stack}";
    return MaterialApp(
      home: Scaffold(
        body: SafeArea(
          child: SingleChildScrollView(
            padding: EdgeInsetsDirectional.all(16),
            child: SelectableText(text, style: TextStyle(fontSize: 12)),
          ),
        ),
      ),
    );
  }
}

GlobalKey<_InitializeAppState> appStateKey = GlobalKey();
GlobalKey<PageNavigationFrameworkState> pageNavigationFrameworkKey =
    GlobalKey();

class InitializeApp extends StatefulWidget {
  InitializeApp({Key? key}) : super(key: key);

  @override
  State<InitializeApp> createState() => _InitializeAppState();
}

class _InitializeAppState extends State<InitializeApp> {
  void refreshAppState() {
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return App(key: ValueKey("Main App"));
  }
}

class App extends StatelessWidget {
  const App({Key? key}) : super(key: key);

  @override
  Widget build(BuildContext context) {
    print("Rebuilt Material App");
    WidgetsBinding.instance.addPostFrameCallback((_) => syncLauncherIcon());
    return MaterialApp(
      showPerformanceOverlay: kProfileMode,
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      locale:
          enableDevicePreview ? DevicePreview.locale(context) : context.locale,
      shortcuts: shortcuts,
      actions: keyboardIntents,
      themeAnimationDuration: Duration(milliseconds: 400),
      themeAnimationCurve: CustomDelayedCurve(),
      key: ValueKey('CashewAppMain'),
      title: 'Pecan',
      theme: getLightTheme(),
      darkTheme: getDarkTheme(),
      scrollBehavior: ScrollBehaviorOverride(),
      themeMode: getSettingConstants(appStateSettings)["theme"],
      home: HandleWillPopScope(
        child: Stack(
          children: [
            Row(
              children: [
                NavigationSidebar(key: sidebarStateKey),
                Expanded(
                    child: Stack(
                  children: [
                    InitialPageRouteNavigator(),
                    GlobalSnackbar(key: snackbarKey),
                  ],
                )),
              ],
            ),
            EnableSignInWithGoogleFlyIn(),
            GlobalLoadingIndeterminate(key: loadingIndeterminateKey),
            GlobalLoadingProgress(key: loadingProgressKey),
          ],
        ),
      ),
      builder: (context, child) {
        if (kReleaseMode) {
          ErrorWidget.builder = (FlutterErrorDetails errorDetails) {
            return Container(color: Colors.transparent);
          };
        }

        Widget mainWidget = OnAppResume(
          updateGlobalAppLifecycleState: true,
          onAppResume: () async {
            await setHighRefreshRate();
            scanForPaymentSuggestions();
          },
          child: InitializeBiometrics(
            child: InitializeNotificationService(
              child: InitializeAppLinks(
                child: WatchForDayChange(
                  child: WatchSelectedWalletPk(
                    child: WatchAllWallets(
                      child: child ?? SizedBox.shrink(),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );

        if (kIsWeb) {
          return FadeIn(
              duration: Duration(milliseconds: 1000), child: mainWidget);
        } else {
          return mainWidget;
        }
      },
      // ),
    );
  }
}
