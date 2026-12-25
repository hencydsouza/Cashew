# Pecan feature docs

Design docs for planned work, in the order we intend to do it. Status is as of 2026-12-24.

| # | Work | Status | Doc | Depends on |
|---|------|--------|-----|------------|
| 1 | Toolchain upgrade (Flutter 3.19.6 to a current stable, staged; now on 3.27.4) | Rungs 1 and 2 released; rung 3 (3.29.3) parked on local branch `toolchain-3.29`, starts on an emulator | `2026-12-18-toolchain-upgrade-plan.md` | nothing |
| 2 | AI foundation (shared client, settings, key storage, tool layer, activity log) | Released; settings and connection test run on a phone | `2026-12-18-ai-foundation-design.md` | 1 (for the newer package options) |
| 3 | AI payment suggestions (SMS, notifications, Gmail) | Design approved by owner ("fine fine"). Released in pecan.16 and pecan.17 (SMS catch-up and notifications, inbox, learning, card bill marking, duplicate flag, subscription from history, privacy fixes; schema 48). Inbox tools (read again, select several to dismiss or add with one category) are on `feat/suggestion-inbox-tools` (5.4.4+436): unit-tested; on a phone, selection and the start of a re-read of 178 real suggestions were run, bulk add and bulk dismiss were not. Not built: Gmail source (needs the Gmail API enabled in the Google Cloud project first), live SMS while the app is open | `2026-12-18-ai-payment-suggestions-design.md` | 2 |
| 4 | AI chat with read-only data tools | Released (6 tools, LangChain.dart, visible tool calls); one question run on a phone. Langfuse tracing is unit-tested, not verified against a live server | `2026-12-18-ai-chat-design.md` | 2 |
| 5 | Credit card support | First version on `feat/suggestion-inbox-tools` (card details on an account, payment matched to its card, card bill as a transfer; schema 49): unit-tested, migration run on a phone. Statement balance, available credit and reminders not built | `2026-12-18-credit-cards-notes.md` | 3 helps (account hint to card wallet) |
| 6 | CSV import presets (Buckwheat) | Released in pecan.15 (5.4.4+433). Review sheet opened on a phone; the save step is only unit-tested | `2026-12-21-import-presets-design.md` | nothing |

Later, not scheduled: "new suggestion" notification, always-on native SMS/notification receiver, a "create this account" button on a suggestion, an MCP server so other AI apps can reach Pecan data.

Conventions for building any of these are in `CLAUDE.md` and the `pecan-*` skills in `.agents/skills/`.