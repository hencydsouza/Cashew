import 'package:budget/colors.dart';
import 'package:budget/pages/aiToolsPage.dart';
import 'package:budget/pages/autoTransactionsPageEmail.dart';
import 'package:budget/pages/paymentSuggestionsPage.dart';
import 'package:budget/struct/paymentSuggestionSources.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiLangfuse.dart';
import 'package:budget/struct/aiModel.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiLog.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/globalSnackbar.dart';
import 'package:budget/widgets/noResults.dart';
import 'package:budget/widgets/openPopup.dart';
import 'package:budget/widgets/openSnackbar.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:budget/widgets/util/debouncer.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

class AiSettingsPage extends StatefulWidget {
  const AiSettingsPage({super.key});

  @override
  State<AiSettingsPage> createState() => _AiSettingsPageState();
}

class _AiSettingsPageState extends State<AiSettingsPage> {
  late final TextEditingController _baseUrlController =
      TextEditingController(text: appStateSettings["aiBaseUrl"] ?? "");
  late final TextEditingController _modelController =
      TextEditingController(text: appStateSettings["aiModel"] ?? "");
  final TextEditingController _apiKeyController = TextEditingController();
  late final TextEditingController _tracingHostController =
      TextEditingController(text: appStateSettings["aiTracingHost"] ?? "");
  late final TextEditingController _tracingPublicKeyController =
      TextEditingController(text: appStateSettings["aiTracingPublicKey"] ?? "");
  late final TextEditingController _tracingProjectIdController =
      TextEditingController(text: appStateSettings["aiTracingProjectId"] ?? "");
  final TextEditingController _tracingSecretController = TextEditingController();
  final Debouncer _debouncer = Debouncer(milliseconds: 600);

  @override
  void initState() {
    super.initState();
    readAiApiKey().then((key) {
      if (mounted) _apiKeyController.text = key;
    });
    readAiTracingSecret().then((key) {
      if (mounted) _tracingSecretController.text = key;
    });
  }

  @override
  void dispose() {
    _baseUrlController.dispose();
    _modelController.dispose();
    _apiKeyController.dispose();
    _tracingHostController.dispose();
    _tracingPublicKeyController.dispose();
    _tracingProjectIdController.dispose();
    _tracingSecretController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    await updateSettings("aiBaseUrl", _baseUrlController.text.trim(),
        updateGlobalState: false);
    await updateSettings("aiModel", _modelController.text.trim(),
        updateGlobalState: false);
    await writeAiApiKey(_apiKeyController.text);
    await updateSettings("aiTracingHost", _tracingHostController.text.trim(),
        updateGlobalState: false);
    await updateSettings(
        "aiTracingPublicKey", _tracingPublicKeyController.text.trim(),
        updateGlobalState: false);
    await updateSettings(
        "aiTracingProjectId", _tracingProjectIdController.text.trim(),
        updateGlobalState: false);
    await writeAiTracingSecret(_tracingSecretController.text);
  }

  void _saveSoon() => _debouncer.run(_save);

  Widget _padded(Widget child) => Padding(
        padding: const EdgeInsetsDirectional.symmetric(
            horizontal: 13, vertical: 5),
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      dragDownToDismiss: true,
      title: "ai-assistant".tr(),
      listWidgets: [
        SettingsContainerSwitch(
          title: "ai-enable".tr(),
          description: "ai-enable-description".tr(),
          initialValue: appStateSettings["aiEnabled"] == true,
          onSwitched: (value) {
            updateSettings("aiEnabled", value,
                updateGlobalState: false, pagesNeedingRefresh: [3]);
          },
          icon: appStateSettings["outlinedIcons"]
              ? Icons.auto_awesome_outlined
              : Icons.auto_awesome_rounded,
        ),
        _padded(TextInput(
          labelText: "ai-base-url".tr(),
          controller: _baseUrlController,
          keyboardType: TextInputType.url,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) {
            setState(() {}); // refreshes the http:// warning below
            _saveSoon();
          },
        )),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 20, vertical: 2),
          child: TextFont(
            text: _baseUrlController.text.trim().toLowerCase().startsWith("http://")
                ? "ai-insecure-url-warning".tr()
                : "ai-base-url-hint".tr(),
            fontSize: 13,
            maxLines: 4,
            textColor:
                _baseUrlController.text.trim().toLowerCase().startsWith("http://")
                    ? Theme.of(context).colorScheme.error
                    : getColor(context, "textLight"),
          ),
        ),
        _padded(TextInput(
          labelText: "ai-model".tr(),
          controller: _modelController,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) => _saveSoon(),
        )),
        _padded(TextInput(
          labelText: "ai-api-key".tr(),
          controller: _apiKeyController,
          obscureText: true,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) => _saveSoon(),
        )),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 20, vertical: 2),
          child: TextFont(
            text: "ai-api-key-description".tr(),
            fontSize: 13,
            maxLines: 3,
            textColor: getColor(context, "textLight"),
          ),
        ),
        SettingsContainerSwitch(
          title: "ai-allow-chat".tr(),
          description: "ai-allow-chat-description".tr(),
          initialValue: appStateSettings["aiAllowChat"] == true,
          onSwitched: (value) {
            updateSettings("aiAllowChat", value,
                updateGlobalState: false, pagesNeedingRefresh: [3]);
          },
          icon: appStateSettings["outlinedIcons"]
              ? Icons.chat_outlined
              : Icons.chat_rounded,
        ),
        SettingsContainerSwitch(
          title: "ai-allow-suggestions".tr(),
          description: "ai-allow-suggestions-description".tr(),
          initialValue: appStateSettings["aiAllowSuggestions"] == true,
          onSwitched: (value) async {
            await updateSettings("aiAllowSuggestions", value,
                updateGlobalState: false, pagesNeedingRefresh: [0, 3]);
            if (value == false) return;
            if (await requestSmsPermission() == false)
              openSnackbar(SnackbarMessage(
                title: "ai-suggestions-sms-denied".tr(),
                icon: appStateSettings["outlinedIcons"]
                    ? Icons.warning_outlined
                    : Icons.warning_rounded,
              ));
            initNotificationScanning();
            scanForPaymentSuggestions(force: true);
          },
          icon: appStateSettings["outlinedIcons"]
              ? Icons.sms_outlined
              : Icons.sms_rounded,
        ),
        SettingsContainerOpenPage(
          openPage: const PaymentSuggestionsPage(),
          title: "payment-suggestions".tr(),
          description: "payment-suggestions-description".tr(),
          icon: appStateSettings["outlinedIcons"]
              ? Icons.inbox_outlined
              : Icons.inbox_rounded,
        ),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 20, vertical: 10),
          child: Center(
            child: Button(
              label: "ai-test-connection".tr(),
              onTap: () async {
                await _save();
                await openLoadingPopupTryCatch(
                  () async {
                    final reply = await aiPing(await loadAiConfig());
                    return reply;
                  },
                  onSuccess: (reply) => openSnackbar(SnackbarMessage(
                    title: "ai-test-success".tr(),
                    description: reply.toString(),
                    icon: appStateSettings["outlinedIcons"]
                        ? Icons.check_circle_outline
                        : Icons.check_circle_rounded,
                  )),
                  onError: (e) => openSnackbar(SnackbarMessage(
                    title: "ai-test-error".tr(),
                    description: aiErrorMessage(e),
                    icon: appStateSettings["outlinedIcons"]
                        ? Icons.warning_outlined
                        : Icons.warning_rounded,
                  )),
                );
              },
            ),
          ),
        ),
        SettingsContainerOpenPage(
          openPage: AiToolsPage(),
          title: "ai-tools".tr(),
          description: "ai-tools-description".tr(),
          icon: appStateSettings["outlinedIcons"]
              ? Icons.manage_search_outlined
              : Icons.manage_search_rounded,
        ),
        SettingsHeader(title: "ai-tracing".tr()),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 20, vertical: 4),
          child: TextFont(
            text: "ai-tracing-intro".tr(),
            fontSize: 13,
            maxLines: 8,
            textColor: getColor(context, "textLight"),
          ),
        ),
        SettingsContainerSwitch(
          title: "ai-tracing-enable".tr(),
          initialValue: appStateSettings["aiTracingEnabled"] == true,
          onSwitched: (value) {
            updateSettings("aiTracingEnabled", value, updateGlobalState: false);
          },
          icon: appStateSettings["outlinedIcons"]
              ? Icons.timeline_outlined
              : Icons.timeline_rounded,
        ),
        _padded(TextInput(
          labelText: "ai-tracing-host".tr(),
          controller: _tracingHostController,
          keyboardType: TextInputType.url,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) => _saveSoon(),
        )),
        _padded(TextInput(
          labelText: "ai-tracing-public-key".tr(),
          controller: _tracingPublicKeyController,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) => _saveSoon(),
        )),
        _padded(TextInput(
          labelText: "ai-tracing-secret-key".tr(),
          controller: _tracingSecretController,
          obscureText: true,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) => _saveSoon(),
        )),
        _padded(TextInput(
          labelText: "ai-tracing-project-id".tr(),
          controller: _tracingProjectIdController,
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          padding: EdgeInsetsDirectional.zero,
          onChanged: (_) => _saveSoon(),
        )),
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(horizontal: 20, vertical: 10),
          child: Center(
            child: Button(
              label: "ai-tracing-test".tr(),
              onTap: () async {
                await _save();
                await openLoadingPopupTryCatch(
                  () async => pingLangfuse(await loadLangfuseConfig()),
                  onSuccess: (_) => openSnackbar(SnackbarMessage(
                    title: "ai-tracing-test-success".tr(),
                    icon: appStateSettings["outlinedIcons"]
                        ? Icons.check_circle_outline
                        : Icons.check_circle_rounded,
                  )),
                  onError: (e) => openSnackbar(SnackbarMessage(
                    title: "ai-tracing-test-error".tr(),
                    description: aiErrorMessage(e),
                    icon: appStateSettings["outlinedIcons"]
                        ? Icons.warning_outlined
                        : Icons.warning_rounded,
                  )),
                );
              },
            ),
          ),
        ),
        SettingsContainerOpenPage(
          openPage: AiActivityLogPage(),
          title: "ai-activity-log".tr(),
          description: "ai-activity-log-description".tr(),
          icon: appStateSettings["outlinedIcons"]
              ? Icons.ballot_outlined
              : Icons.ballot_rounded,
        ),
      ],
    );
  }
}

class AiActivityLogPage extends StatefulWidget {
  const AiActivityLogPage({super.key});

  @override
  State<AiActivityLogPage> createState() => _AiActivityLogPageState();
}

class _AiActivityLogPageState extends State<AiActivityLogPage> {
  late Future<List<Map<String, dynamic>>> _entries = readAiLog();

  Widget _entry(BuildContext context, Map<String, dynamic> entry) {
    final failed = entry["error"] != null;
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 13, vertical: 5),
      child: Container(
        padding: const EdgeInsetsDirectional.all(14),
        decoration: BoxDecoration(
          color: getColor(context, "lightDarkAccent"),
          borderRadius: BorderRadiusDirectional.circular(15),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextFont(
              text:
                  "${entry["time"].toString().replaceFirst("T", " ").split(".").first} · ${entry["feature"]} · ${entry["model"]} · ${entry["milliseconds"]} ms",
              fontSize: 13,
              maxLines: 2,
              textColor: getColor(context, "textLight"),
            ),
            SizedBox(height: 6),
            TextFont(
              text: "${"ai-activity-log-sent".tr()}: ${entry["request"]}",
              fontSize: 14,
              maxLines: 6,
            ),
            SizedBox(height: 6),
            TextFont(
              text:
                  "${"ai-activity-log-received".tr()}: ${entry["response"] ?? entry["error"] ?? ""}",
              fontSize: 14,
              maxLines: 8,
              textColor: failed
                  ? Theme.of(context).colorScheme.error
                  : getColor(context, "black"),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      dragDownToDismiss: true,
      title: "ai-activity-log".tr(),
      slivers: [
        SliverToBoxAdapter(
          child: FutureBuilder<List<Map<String, dynamic>>>(
            future: _entries,
            builder: (context, snapshot) {
              final entries = (snapshot.data ?? []).reversed.toList();
              if (snapshot.connectionState != ConnectionState.done) {
                return SizedBox.shrink();
              }
              if (entries.isEmpty) {
                return NoResults(message: "ai-activity-log-empty".tr());
              }
              return Column(
                children: [
                  Padding(
                    padding: const EdgeInsetsDirectional.only(top: 5, bottom: 10),
                    child: Button(
                      label: "ai-activity-log-clear".tr(),
                      onTap: () async {
                        await clearAiLog();
                        setState(() => _entries = readAiLog());
                      },
                    ),
                  ),
                  ...entries.map((entry) => _entry(context, entry)),
                ],
              );
            },
          ),
        ),
      ],
    );
  }
}
