# AI chat with read-only data tools

Status: built on LangChain.dart (6 tools, catalog, tracing), tested end to end against a real model and on a phone. Date: 2026-12-21. Depends on: AI foundation.

## Intent and why

The owner wants to talk to an AI inside Pecan that can look at their finances on its own: summarize a month, compare periods, find big recurring charges, check budgets. First version is a chat, read-only.

## Goals

- A chat screen where the user asks questions and gets streamed answers.
- The AI fetches data itself by calling tools. It sees only what tools return, never a copy of the database.
- Answers are correct about meaning: income versus expense, transfers, multiple currencies, upcoming items.

## Non-goals

- The AI cannot add, edit or delete anything in the first version.
- No voice, no image input, no sharing a chat out of the app.
- No MCP server (a later adapter over the same tool layer).

## Anti-goals

- Dumping the full transaction table into the prompt.
- A confidently wrong answer because a tool returned raw rows with unlabelled signs or mixed currencies.
- An endless tool-calling loop or a huge token bill.

## What the code already gives us (recon)

- One data gateway: `FinanceDatabase` (`database/tables.dart`) with many `get*`/`watch*` reads for transactions, wallets, budgets, objectives, upcoming items and totals. Tools can wrap these.
- Meaning pitfalls: the amount sign depends on the `income` flag, transfers are paired transactions (`pairedTransactionFk`), wallets have different currencies and the app converts through `amountRatioToPrimaryCurrency`, and `TransactionSpecialType` (upcoming, subscription, repetitive, credit, debt) changes what a row is.

## Candidate tools (first version, all read-only)

- `spending_summary(range, group_by)`: totals by category, wallet or day, in the primary currency, income and expense separated.
- `list_transactions(filters, limit)`: capped, with explicit sign and currency fields.
- `budget_status(budget?)`: spent, limit, remaining, period.
- `wallet_balances()`: per account and total.
- `upcoming_and_subscriptions(range)`: scheduled and recurring items.
- `objectives_and_loans()`: goals and lent/borrowed status.

Each result carries labelled fields and a short note on conventions so the model cannot misread them.

## Approach

- Tool loop with a hard cap on rounds (suggested 5) and on rows per call.
- Chat page built from house widgets (`PageFramework`, `TextFont`, `Tappable`, Material You colors). No third-party chat UI package: the usable ones on the current toolchain are old, and they fight Pecan's theming.
- Replies rendered with `flutter_markdown` (0.7.4 works on the current toolchain).
- Streaming via the foundation client.

## Left to the builder

Message bubble styling, history length, tool result formatting, token budgeting, empty and error states.

## Open questions

- Is chat history saved on the device between sessions, or cleared on exit? (Privacy default: not saved.)
- Where does the entry point live (home screen, settings, a button on the transactions page)?
- Should tool calls be visible to the user in the chat ("looked at spending by category")?

## Decisions made while building (2026-12-21)

**Layers** (each one knows nothing about the layer above it):

1. `struct/aiToolLoop.dart`: `aiRunWithTools()`, the provider-agnostic tool loop (cap of 5 rounds, the last round is sent without tools so it always ends in text, oversized tool results are replaced by an instruction to narrow the request). It lives in the foundation, so payment suggestions reuse it.
2. `struct/aiFinance.dart`: `FinanceFacts`, the one place that decides what a stored transaction means. No AI concepts. Rules match the app's own totals: only `paid` rows count, amounts are signed, everything is also converted to the primary currency, and each row gets a kind (expense, income, transfer, adjustment, loan, scheduled) so transfers, loans and balance corrections never count as spending or income. Skipped scheduled items are never returned.
3. `struct/aiFinanceTools.dart`: thin tools (JSON schema, argument validation with errors the model can read and correct from, one call into layer 2). Shared helpers: `_Args`, `resolveFinanceRange` (named periods or explicit dates), and the schema fragments. Dependencies (`facts`, `now`) are injected, so the tools run against any database and clock.
4. `struct/aiChatSession.dart` (logic) and `pages/aiChatPage.dart` (UI, house widgets, `PageFramework` with `bodyBuilder` for a pinned composer).

**Answers:**
- History is kept in memory only and trimmed to the last 10 turns (whole turns, so a tool call is never separated from its result). Closing the chat discards it.
- Entry point: a tile in More Actions, shown only when AI and chat access are both on.
- Tool use is visible: each answer lists what was looked at ("Checked spending totals"), and the live status shows it while working.
- **Not streamed.** The foundation's streaming is text-only and cannot carry tool calls, so the chat runs the tool rounds with `aiChat()` and shows the final answer when it arrives. Streaming the last turn is a later polish (an extra request).
- Replies are rendered with `flutter_markdown` 0.7.7 (discontinued, but it is the newest line that works on Dart 3.6; its maintained fork needs Dart 3.9).

**Tools (all read-only):** `spending_summary`, `list_transactions`, `wallet_balances`, `budget_status`, `upcoming_payments`, `goals_and_loans`.

**One definition of each rule, shared with the screens:**
- `struct/financeRules.dart` now holds `determineBudgetPolarity`, `getIsDifferenceOnlyLoan`, `getDifferenceOfLoan` and `calculateObjectiveProgress`, moved out of `budgetPage.dart` and `objectivesListPage.dart` (which re-export them, so existing imports are unchanged). The objective progress widget and the AI now call the same function, so a goal or loan can never read differently in chat than on its screen.
- `budget_status` measures a budget with the app's own `watchTotalOfBudget` over the app's own `getBudgetDate` period, times the same polarity the budget card uses.
- Scheduled items (`upcoming_payments`) are returned only by their own tool and are never part of spent or received.

**Verified:**
- 49 unit tests across the AI layers (mocked HTTP for the client; real SQL on an in-memory database for the finance layer and tools, using the app's real currency conversion, budget total and objective progress).
- `test/aiChat_live_test.dart` (opt-in, needs `PECAN_LIVE_AI_URL` and `free_llm_api_key`) drives the whole chat against a real OpenAI-compatible model (`auto` on a local gateway) over the known fixture: it picked the right tool each time, stated 70 spent (not counting the loan or the transfer), the Food budget at 70 of 100, the overdue 800 rent and a 955 total across currencies, kept context on a follow-up without re-querying, and refused to delete data.

**Not verified:** the chat screen on a device or emulator, and the extracted objective-progress widget running in the app (it compiles and analyzes clean in isolation; a full app build is pending).

## Rebuilt on a framework (2026-12-21)

The first version used a hand-rolled client, tool loop and session. It now runs on LangChain.dart (`ChatOpenAI`, `ToolsAgent`, `AgentExecutor`), pinned at 0.7.7+2 / 0.7.3 because newer releases need `meta ^1.16` or Dart 3.8+ (see the `pecan-ai-layer` skill). What we still own is only what the framework lacks:

- `PecanChatModel`: observation, error mapping, a timeout that is not retried, and a forced tool call as the first step of every question.
- `PecanToolsAgent`: the framework (0.7.7) repeats the assistant message once per call when a model asks for several tools in one turn, which strict servers reject; this keeps the first call.
- `PecanChatMemory`: stores each answer with a compact note of the tool results.
- `AiTurn` observers: the activity log and opt-in Langfuse tracing (OpenTelemetry over HTTP; no Dart SDK exists for Langfuse or LangSmith).
- The tool catalog (`aiToolCatalog`) with a switch per tool, and visible tool calls in the chat (tap a call for its arguments and result).

**Failures found by testing against a real, weak model, and how they were fixed** (each has a regression test):
- It invented amounts for follow-up questions because its history held answers but not the data behind them. Fixed structurally: the first model call must be a tool call (with `no_lookup_needed` for greetings and refusals) and the memory carries the data note.
- `spending_summary` with `kind: expense` still reported `received: 0` and a net, which the model read as "no income". A filter that removes a side now removes that figure and says which filters apply.
- Free gateways answer bursts with HTTP 429; the app shows a translated "rate limited" message, and the live test waits and retries.

