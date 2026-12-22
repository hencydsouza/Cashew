import 'package:budget/colors.dart';
import 'package:budget/struct/aiConfig.dart';
import 'package:budget/struct/aiFinanceTools.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/settingsContainers.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';

// The catalog of everything the AI can look up, with a switch for each tool. Chat only
// offers the model the tools that are on (see enabledAiTools).
class AiToolsPage extends StatelessWidget {
  const AiToolsPage({super.key});

  @override
  Widget build(BuildContext context) {
    registerFinanceTools(); // the catalog is filled in by the features that own tools
    return PageFramework(
      dragDownToDismiss: true,
      title: "ai-tools".tr(),
      listWidgets: [
        Padding(
          padding: const EdgeInsetsDirectional.symmetric(
              horizontal: 20, vertical: 6),
          child: TextFont(
            text: "ai-tools-intro".tr(),
            fontSize: 14,
            maxLines: 6,
            textColor: getColor(context, "textLight"),
          ),
        ),
        for (final tool in aiToolCatalog.values)
          SettingsContainerSwitch(
            title: tool.titleKey.tr(),
            description:
                "${"ai-tool-read-only".tr()} · ${tool.summaryKey.tr()}",
            initialValue: aiToolEnabled(tool.name),
            onSwitched: (enabled) {
              final off = List<String>.from(
                  appStateSettings["aiDisabledTools"] ?? const []);
              enabled
                  ? off.remove(tool.name)
                  : (off.contains(tool.name) ? null : off.add(tool.name));
              updateSettings("aiDisabledTools", off, updateGlobalState: false);
            },
            icon: appStateSettings["outlinedIcons"]
                ? Icons.manage_search_outlined
                : Icons.manage_search_rounded,
          ),
      ],
    );
  }
}
