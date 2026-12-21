import 'package:budget/colors.dart';
import 'package:budget/struct/aiChatSession.dart';
import 'package:budget/struct/aiClient.dart';
import 'package:budget/struct/aiFinance.dart';
import 'package:budget/struct/aiFinanceTools.dart';
import 'package:budget/struct/aiTools.dart';
import 'package:budget/struct/databaseGlobal.dart';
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
  final List<String> tools; // already translated, shown above the answer
  final bool isError;
  const _ChatLine(
      {required this.fromUser,
      required this.text,
      this.tools = const [],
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
  final List<String> _liveTools = [];
  AiChatSession? _session;
  ScrollController? _scroll;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    registerFinanceTools();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _toolLabel(String name) => "ai-chat-tool-$name".tr();

  Future<AiChatSession> _getSession() async {
    final existing = _session;
    if (existing != null) return existing;
    final facts = await FinanceFacts.load(database);
    return _session = AiChatSession(
      tools: aiToolRegistry.values.toList(),
      systemPrompt: buildChatSystemPrompt(DateTime.now(), facts.primaryCurrency),
    );
  }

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
    setState(() {
      _lines.add(_ChatLine(fromUser: true, text: text));
      _busy = true;
      _liveTools.clear();
    });
    _scrollToBottom();
    try {
      final session = await _getSession();
      final answer = await session.ask(text, onToolCall: (name) {
        if (mounted) setState(() => _liveTools.add(_toolLabel(name)));
      });
      if (!mounted) return;
      setState(() => _lines.add(_ChatLine(
            fromUser: false,
            text: answer.text.isEmpty ? "ai-chat-empty-answer".tr() : answer.text,
            tools: answer.toolNames.map(_toolLabel).toSet().toList(),
          )));
    } catch (e) {
      print("Error in AI chat: " + e.toString());
      if (!mounted) return;
      setState(() => _lines
          .add(_ChatLine(fromUser: false, text: aiErrorMessage(e), isError: true)));
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _liveTools.clear();
    });
    _scrollToBottom();
  }

  Widget _bubble(BuildContext context, _ChatLine line) {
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
            for (final tool in line.tools)
              Padding(
                padding: const EdgeInsetsDirectional.only(bottom: 4),
                child: TextFont(
                  text: tool,
                  fontSize: 12,
                  textColor: getColor(context, "textLight"),
                ),
              ),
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
      child: TextFont(
        text: _liveTools.isEmpty
            ? "ai-chat-thinking".tr()
            : _liveTools.toSet().join(" · "),
        fontSize: 13,
        maxLines: 3,
        textColor: getColor(context, "textLight"),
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
                        (context, i) => _bubble(context, _lines[i]),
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
