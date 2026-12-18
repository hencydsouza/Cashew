---
name: pecan-theming-responsive
description: "Explains how Pecan styles UI: getColor semantic colors, accent colorScheme, dynamicPastel shading, the materialYou and outlinedIcons settings, directional geometry, iOS-vs-Material branching, responsive/sidebar helpers and shared animation widgets. Use when styling widgets, choosing colors or icons, making layouts adaptive, or adding animations in the Flutter app."
---

# Pecan theming and responsive UI

- **Semantic colors:** `getColor(context, "black" | "textLight" | "lightDarkAccent" | "expenseAmount" | ...)`, backed by a string-keyed `AppColors` extension. Add a new key to both the light and dark maps in `colors.dart`. An unknown key silently falls back to red (`colors.dart:12-120`).
- **Accent colors come from `Theme.of(context).colorScheme.*`**, seeded from `appStateSettings["accentColor"]`. Never hard-code an accent hex (`colors.dart:385-414`).
- **Shade with `dynamicPastel(context, color, amountLight:, amountDark:)`**, `lightenPastel` and `darkenPastel` instead of opacity math or manual brightness branches (`colors.dart:191-248`; 182 uses).
- **Surfaces branch on `appStateSettings["materialYou"]`:** Material You uses `dynamicPastel(colorScheme.secondaryContainer ...)`, otherwise `getColor(context, "lightDarkAccent")`. A new surface must look right in both modes (`pages/aboutPage.dart:40-44`).
- **Icons come as a pair:** `appStateSettings["outlinedIcons"] ? Icons.x_outlined : Icons.x_rounded`. Never plain `Icons.x` (`functions.dart:772-800`).
- **Use directional geometry:** `EdgeInsetsDirectional`, `BorderRadiusDirectional`, `AlignmentDirectional` (1,139 vs 22).
- **Platform differences:** `getPlatform() == PlatformOS.isIOS` (radius `10 : 15`, no splash on iOS), not `dart:io Platform` (`functions.dart:1336`). Pass `ignoreEmulation: true` when native APIs need the real OS.
- **Responsive layout:** `getIsFullScreen(context)` (sidebar at 700px+), `enableDoubleColumn(context)`, `getHorizontalPaddingConstrained(context)`, `MediaQuery.sizeOf(context)`. Pages call the helpers and never compare widths themselves (`widgets/navigationSidebar.dart:23-63`).
- **Animate with the shared helpers:** `AnimatedSizeSwitcher`, `AnimatedExpanded(expand:)`, `FadeIn`, `ScaledAnimatedSwitcher`, `OpenContainerNavigation` (`widgets/animatedExpanded.dart`, `widgets/fadeIn.dart`).
- **Colors persisted as hex strings** go through `HexColor(...)` and `toHexString` (`colors.dart:250,275`).
