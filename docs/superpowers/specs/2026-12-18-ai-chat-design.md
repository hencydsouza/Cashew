# AI chat with read-only data tools

Status: draft. Date: 2026-12-18. Depends on: AI foundation.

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
