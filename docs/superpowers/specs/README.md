# Pecan feature docs

Design docs for planned work, in the order we intend to do it. Status is as of 2026-12-23.

| # | Work | Status | Doc | Depends on |
|---|------|--------|-----|------------|
| 1 | Toolchain upgrade (Flutter 3.19.6 to a current stable, staged; now on 3.27.4) | Rungs 1 and 2 released; rung 3 (3.29.3) parked on local branch `toolchain-3.29`, starts on an emulator | `2026-12-18-toolchain-upgrade-plan.md` | nothing |
| 2 | AI foundation (shared client, settings, key storage, tool layer, activity log) | Released; settings and connection test run on a phone | `2026-12-18-ai-foundation-design.md` | 1 (for the newer package options) |
| 3 | AI payment suggestions (SMS, notifications, Gmail) | Design approved by owner ("fine fine") | `2026-12-18-ai-payment-suggestions-design.md` | 2 |
| 4 | AI chat with read-only data tools | Released (6 tools, LangChain.dart, visible tool calls); one question run on a phone. Langfuse tracing is unit-tested, not verified against a live server | `2026-12-18-ai-chat-design.md` | 2 |
| 5 | Credit card support | Notes only, not brainstormed | `2026-12-18-credit-cards-notes.md` | 3 helps (account hint to card wallet) |
| 6 | CSV import presets (Buckwheat) | Built, review sheet not phone-tested | `2026-12-21-import-presets-design.md` | nothing |

Later, not scheduled: "new suggestion" notification, always-on native SMS/notification receiver, a "create this account" button on a suggestion, an MCP server so other AI apps can reach Pecan data.

Conventions for building any of these are in `CLAUDE.md` and the `pecan-*` skills in `.agents/skills/`.
