import 'package:langchain/langchain.dart';
import 'package:langchain_core/agents.dart';
import 'package:langchain_core/chains.dart';
import 'package:langchain_core/chat_models.dart';
import 'package:langchain_core/prompts.dart';
import 'package:langchain_core/tools.dart';

// LangChain.dart's tools agent, with one fix. When a model asks for several tools in one turn
// (qwen and many others do), the framework (0.7.7) repeats the assistant message once per
// call, which strict servers reject. This keeps the first call and the assistant message
// that goes with it; the model asks for the rest on its next turn. The one-at-a-time
// request option (parallelToolCalls: false, set in aiModel.dart) means this rarely fires.
class PecanToolsAgent extends ToolsAgent {
  PecanToolsAgent({required super.llmChain, required super.tools});

  // [historyKey] is the placeholder the conversation memory fills in the prompt.
  factory PecanToolsAgent.create({
    required BaseChatModel llm,
    required List<Tool> tools,
    required String systemPrompt,
    required String historyKey,
  }) {
    return PecanToolsAgent(
      llmChain: LLMChain(
        llm: llm,
        llmOptions: llm.defaultOptions.copyWith(tools: tools),
        prompt: ToolsAgent.createPrompt(
          systemChatMessage: SystemChatMessagePromptTemplate(
            // braces are template syntax; escape them so the prompt is used as written
            prompt: PromptTemplate(
              inputVariables: const {},
              template:
                  systemPrompt.replaceAll("{", "{{").replaceAll("}", "}}"),
            ),
          ),
          extraPromptMessages: [MessagesPlaceholder(variableName: historyKey)],
        ),
      ),
      tools: tools,
    );
  }

  @override
  Future<List<BaseAgentAction>> plan(final AgentPlanInput input) async {
    final actions = await super.plan(input);
    if (actions.length <= 1 || actions.first is! AgentAction) return actions;
    final first = actions.first as AgentAction;
    final message = first.messageLog.whereType<AIChatMessage>().first;
    final kept = message.toolCalls.firstWhere((c) => c.id == first.id);
    return [
      AgentAction(
        id: first.id,
        tool: first.tool,
        toolInput: first.toolInput,
        log: first.log,
        messageLog: [
          AIChatMessage(content: message.content, toolCalls: [kept])
        ],
      ),
    ];
  }
}
