---
name: pecan-ui-primitives
description: "Covers the house UI building blocks in Pecan (PageFramework, pushRoute/popRoute, openPopup/openBottomSheet/openSnackbar, TextFont/Tappable/Button/TextInput, SettingsContainer, add/edit page shape). Use when building or editing screens, dialogs, bottom sheets, settings rows or forms in the Flutter app."
---

# Pecan UI primitives

- **Screens use `PageFramework(title: "key".tr(), ...)`**, which supplies the sliver app bar, back button, drag-to-dismiss and padding. Do not build a raw `Scaffold`/`AppBar` (`widgets/framework/pageFramework.dart:26`; 35 of 40 pages). A page that needs scroll-to-top keeps `GlobalKey<PageFrameworkState> pageState`.
- **Navigate with `pushRoute(context, Page())` and `popRoute(context, [result])`** from `functions.dart:1023`, not `Navigator.push/pop`. The helpers accept a null context. `Navigator.pop` in `pages/editBudgetPage.dart:768` is a legacy outlier.
- **Popups and toasts use the house helpers:** `openPopup(...)` and `openDeletePopup(...)` (`widgets/openPopup.dart:16,316`), `openBottomSheet(context, PopupFramework(title:, child:))` (`widgets/openBottomSheet.dart:71`), `openSnackbar(SnackbarMessage(...))` (`widgets/openSnackbar.dart:4`). No direct `showDialog` or `showModalBottomSheet`.
- **Use house widgets instead of raw Material ones:** `TextFont` (not `Text`, 445 vs 12), `Tappable` (not InkWell/GestureDetector), `Button`/`ButtonIcon`, `TextInput` (not TextField), `SettingsContainer*` rows, `NoResults` for empty states (`widgets/textWidgets.dart:14`, `tappable.dart:9`, `button.dart:11`).
- **Add/edit pages are one `AddXPage` with an optional model** and a required `RoutesToPopAfterDelete`. Exit goes through `discardChangesPopup(context, previousObject:, currentObject:)` via `onWillPop`, `onBackButton` and `onDragDownToDismiss` (`pages/addWalletPage.dart:347-385`). Titles switch on `widget.x == null`.
- **New widget constructors use `({super.key, ...})`** (329 vs 150 for the older `Key? key` form). `WillPopScope` is used today but deprecated.
- **If `initState` needs `context`**, defer with `Future.delayed(Duration.zero, () async {...})` (`pages/addBudgetPage.dart:363`).
- **Wrap async user actions** in `openLoadingPopupTryCatch(() async {...})` rather than hand-rolled loading flags (`widgets/openPopup.dart:486`).
- **A page that needs a pinned bottom bar** (the AI chat composer) uses `PageFramework(bodyBuilder: (scrollController, physics, sliverAppBar) => Column(...))` with `resizeToAvoidBottomInset: true`, keeping the framework's app bar (`pages/aiChatPage.dart`, `walletDetailsPage.dart`).
