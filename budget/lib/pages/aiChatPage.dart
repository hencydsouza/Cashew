import 'dart:async';
import 'dart:convert';
import 'package:budget/colors.dart';
import 'package:budget/struct/aiChatSession.dart';
import 'package:budget/struct/aiErrors.dart';
import 'package:budget/struct/aiObserve.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:budget/struct/settings.dart';
import 'package:budget/widgets/button.dart';
import 'package:budget/widgets/framework/pageFramework.dart';
import 'package:budget/widgets/tappable.dart';
import 'package:budget/widgets/textInput.dart';
import 'package:budget/widgets/textWidgets.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

class _ChatLine {
  final bool fromUser;
  final String text;
  final List<AiObservation> toolCalls; // shown above the answer, tap for details
  final bool isError;
  const _ChatLine(
      {required this.fromUser,
      required this.text,
      this.toolCalls = const [],
      this.isError = false});
}

class AiChatPage extends StatefulWidget {
  const AiChatPage({super.key});

  @override
  State<AiChatPage> createState() => _AiChatPageState();
}

class _AiChatPageState extends State<AiChatPage> {
  final TextEditingController _controller = TextEditingController();
  final List<_ChatLine> _lines = [];
  final List<AiObservation> _liveCalls = []; // tool calls of the question being answered
  final Set<String> _expanded = {}; // tool call rows that are open
  AiChatSession? _session;
  ScrollController? _scroll;
  bool _busy = false;
  bool _slow = false; // shows "still working" and the Stop button
  int _turn = 0; // bumped by every question and by Stop, so a stopped answer is ignored
  Timer? _slowTimer;

  @override
  void dispose() {
    _slowTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  String _toolLabel(String name) =>
      (aiToolCatalog[name]?.labelKey ?? "ai-chat-tool-$name").tr();

  Future<AiChatSession> _getSession() async =>
      _session ??= await createChatSession();

  void _scrollToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final controller = _scroll;
      if (controller == null || !controller.hasClients) return;
      controller.animateTo(controller.position.maxScrollExtent,
          duration: Duration(milliseconds: 300), curve: Curves.easeOut);
    });
  }

  Future<void> _send([String? preset]) async {
    final text = (preset ?? _controller.text).trim();
    if (text.isEmpty || _busy) return;
    _controller.clear();
    final turn = ++_turn;
    _slowTimer?.cancel();
    _slowTimer = Timer(Duration(seconds: 15), () {
      if (mounted && turn == _turn && _busy) setState(() => _slow = true);
    });
    setState(() {
      _lines.add(_ChatLine(fromUser: true, text: text));
      _busy = true;
      _slow = false;
      _liveCalls.clear();
    });
    _scrollToBottom();
    try {
      final session = await _getSession();
      final answer = await session.ask(text, onToolCall: (call) {
        if (mounted && turn == _turn) setState(() => _liveCalls.add(call));
      });
      if (!mounted || turn != _turn) return; // stopped while waiting
      setState(() => _lines.add(_ChatLine(
            fromUser: false,
            text: answer.text.isEmpty ? "ai-chat-empty-answer".tr() : answer.text,
            toolCalls: answer.toolCalls,
          )));
    } catch (e) {
      print("Error in AI chat: " + e.toString());
      if (!mounted || turn != _turn) return;
      setState(() => _lines
          .add(_ChatLine(fromUser: false, text: aiErrorMessage(e), isError: true)));
    }
    if (!mounted) return;
    _slowTimer?.cancel();
    setState(() {
      _busy = false;
      _slow = false;
      _liveCalls.clear();
    });
    _scrollToBottom();
  }

  // Gives up on the question being waited for. The HTTP call cannot be aborted, so the
  // session is dropped: its late answer goes nowhere and never joins the history.
  void _stop() {
    _turn++;
    _session = null;
    _slowTimer?.cancel();
    setState(() {
      _busy = false;
      _slow = false;
      _liveCalls.clear();
    });
  }

  // One tool call: what was looked up, tappable to see the arguments and the result.
  Widget _toolCallRow(BuildContext context, String id, AiObservation call) {
    final open = _expanded.contains(id);
    final summary = (call.input is Map)
        ? (call.input as Map).entries.map((e) => "${e.key}: ${e.value}").join(" · ")
        : "";
    return Tappable(
      color: Colors.transparent,
      borderRadius: 10,
      onTap: () => setState(() => open ? _expanded.remove(id) : _expanded.add(id)),
      child: Padding(
        padding: const EdgeInsetsDirectional.symmetric(vertical: 4, horizontal: 2),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Icon(
                call.error != null
                    ? (appStateSettings["outlinedIcons"]
                        ? Icons.error_outline
                        : Icons.error_rounded)
                    : (appStateSettings["outlinedIcons"]
                        ? Icons.manage_search_outlined
                        : Icons.manage_search_rounded),
                size: 15,
                color: call.error != null
                    ? Theme.of(context).colorScheme.error
                    : getColor(context, "textLight"),
              ),
              SizedBox(width: 6),
              Flexible(
                child: TextFont(
                  text: _toolLabel(call.name) + (summary.isEmpty ? "" : " · $summary"),
                  fontSize: 12,
                  maxLines: open ? 4 : 1,
                  textColor: getColor(context, "textLight"),
                ),
              ),
            ]),
            if (open) ...[
              SizedBox(height: 4),
              TextFont(
                text: "${"ai-chat-tool-arguments".tr()}: ${call.input is Map ? jsonEncode(call.input) : ""}",
                fontSize: 12,
                maxLines: 6,
                textColor: getColor(context, "textLight"),
              ),
              SizedBox(height: 2),
              TextFont(
                text: "${"ai-chat-tool-result".tr()}: ${_clip(call.error ?? call.output?.toString() ?? "", 1200)}",
                fontSize: 12,
                maxLines: 14,
                textColor: getColor(context, "textLight"),
              ),
            ],
          ],
        ),
      ),
    );
  }

  String _clip(String text, int limit) =>
      text.length <= limit ? text : text.substring(0, limit) + "…";

  Widget _bubble(BuildContext context, int index, _ChatLine line) {
    final colors = Theme.of(context).colorScheme;
    final maxWidth = MediaQuery.sizeOf(context).width * 0.85;
    return Align(
      alignment: line.fromUser
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: Container(
        constraints: BoxConstraints(maxWidth: maxWidth),
        margin: const EdgeInsetsDirectional.symmetric(horizontal: 13, vertical: 5),
        padding: const EdgeInsetsDirectional.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: line.fromUser
              ? colors.secondaryContainer
              : getColor(context, "lightDarkAccent"),
          borderRadius: BorderRadiusDirectional.circular(18),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (int i = 0; i < line.toolCalls.length; i++)
              _toolCallRow(context, "$index-$i", line.toolCalls[i]),
            line.fromUser || line.isError
                ? TextFont(
                    text: line.text,
                    fontSize: 15,
                    maxLines: 50,
                    textColor: line.isError
                        ? colors.error
                        : colors.onSecondaryContainer,
                  )
                : MarkdownBody(
                    data: line.text,
                    selectable: true,
                    // No images: one in a reply would be fetched at once, and its address
                    // could carry the user's data to whoever planted it.
                    sizedImageBuilder: (_) => const SizedBox.shrink(),
                    styleSheet: MarkdownStyleSheet.fromTheme(Theme.of(context))
                        .copyWith(
                      p: TextStyle(
                          fontSize: 15, color: getColor(context, "black")),
                    ),
                  ),
          ],
        ),
      ),
    );
  }

  Widget _emptyState(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 20, vertical: 30),
      child: Column(
        children: [
          TextFont(
            text: "ai-chat-empty-title".tr(),
            fontSize: 20,
            fontWeight: FontWeight.bold,
            textAlign: TextAlign.center,
            maxLines: 3,
          ),
          SizedBox(height: 8),
          TextFont(
            text: "ai-chat-empty-description".tr(),
            fontSize: 14,
            textAlign: TextAlign.center,
            maxLines: 4,
            textColor: getColor(context, "textLight"),
          ),
          SizedBox(height: 20),
          for (final key in [
            "ai-chat-suggestion-1",
            "ai-chat-suggestion-2",
            "ai-chat-suggestion-3",
          ])
            Padding(
              padding: const EdgeInsetsDirectional.symmetric(vertical: 4),
              child: Tappable(
                color: getColor(context, "lightDarkAccent"),
                borderRadius: 18,
                onTap: () => _send(key.tr()),
                child: Padding(
                  padding: const EdgeInsetsDirectional.symmetric(
                      horizontal: 16, vertical: 12),
                  child: TextFont(text: key.tr(), fontSize: 15, maxLines: 3),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _thinking(BuildContext context) {
    return Padding(
      padding: const EdgeInsetsDirectional.symmetric(horizontal: 20, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (int i = 0; i < _liveCalls.length; i++)
            _toolCallRow(context, "live-$i", _liveCalls[i]),
          TextFont(
            text: _slow ? "ai-chat-slow".tr() : "ai-chat-thinking".tr(),
            fontSize: 13,
            maxLines: 3,
            textColor: getColor(context, "textLight"),
          ),
          if (_slow)
            Padding(
              padding: const EdgeInsetsDirectional.only(top: 8),
              child: Button(label: "ai-chat-stop".tr(), onTap: _stop),
            ),
        ],
      ),
    );
  }

  Widget _composer(BuildContext context) {
    return Container(
      padding: EdgeInsetsDirectional.only(
          start: 13,
          end: 13,
          top: 8,
          bottom: MediaQuery.paddingOf(context).bottom + 8),
      color: getColor(context, "lightDarkAccent"),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: TextInput(
              labelText: "ai-chat-input-hint".tr(),
              controller: _controller,
              padding: EdgeInsetsDirectional.zero,
              minLines: 1,
              maxLines: 4,
              textInputAction: TextInputAction.send,
              onSubmitted: (_) => _send(),
            ),
          ),
          SizedBox(width: 8),
          ButtonIcon(
            onTap: _send,
            icon: appStateSettings["outlinedIcons"]
                ? Icons.send_outlined
                : Icons.send_rounded,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return PageFramework(
      dragDownToDismiss: true,
      resizeToAvoidBottomInset: true,
      title: "ai-chat".tr(),
      bodyBuilder: (scrollController, scrollPhysics, sliverAppBar) {
        _scroll = scrollController;
        return Column(
          children: [
            Expanded(
              child: CustomScrollView(
                controller: scrollController,
                physics: scrollPhysics,
                slivers: [
                  sliverAppBar,
                  if (_lines.isEmpty)
                    SliverToBoxAdapter(child: _emptyState(context))
                  else
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, i) => _bubble(context, i, _lines[i]),
                        childCount: _lines.length,
                      ),
                    ),
                  if (_busy) SliverToBoxAdapter(child: _thinking(context)),
                  SliverToBoxAdapter(child: SizedBox(height: 12)),
                ],
              ),
            ),
            _composer(context),
          ],
        );
      },
    );
  }
}
