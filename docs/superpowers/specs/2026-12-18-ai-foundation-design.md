# AI foundation (shared layer)

Status: first version built (not yet phone-tested). Date: 2026-12-21. Platform: Android first.

## Intent and why

Two planned features need an AI model: payment suggestions (turn an SMS, notification or email into a transaction) and a chat that can look through the user's data. Building the AI plumbing inside each feature would duplicate it and leak privacy decisions into two places. So the plumbing is one layer with two consumers. The app was not designed for AI, so this is the layer that makes it possible.

## Goals

- One OpenAI-compatible client that supports plain replies, JSON/structured output, tool calling and streaming, against hosted or self-hosted endpoints.
- One settings screen for it (enable, base URL, model, API key, test connection).
- Safe secret handling: the API key lives in Android secure storage on the device, never in `appStateSettings`, never in the database or backups.
- A tool registry: named, schema-described, read-only functions the AI may call (used by chat, available to suggestions).
- An activity log of what was sent and received, and per-feature switches (for example suggestions allowed, chat data access not).

## Non-goals

- No write tools in the first version (the AI cannot add or change data).
- No on-device model, no server run by us, no model training.
- No MCP server in the app (the tool layer can be wrapped as one later).
- No chat screen or suggestions inbox here. Those are the consumers (see their docs).

## Constraints

- Settings are copied into the database and uploaded in Drive backups (`backupSettings()`), so secrets cannot go there.
- New dependencies must resolve and compile on the current toolchain (Flutter 3.19.6, Dart 3.3), or on the upgraded one if the toolchain upgrade lands first.
- The whole database file is uploaded in backups. Anything stored for AI (logs, history) is subject to that.
- Conventions: `.agents/skills/pecan-*` (layers: logic in `lib/struct/`, screens in `lib/pages/`, settings through `getDefaultPreferences()` and `updateSettings()`).

## Package research (2026-12-18)

"Works here" means the newest version whose Dart/Flutter requirement fits Flutter 3.19.6 (Dart 3.3). The app is now on 3.24.5 (Dart 3.5), which widens the options slightly; re-probe against the current Dart before choosing. Facts are from pub.dev metadata. Source code was not yet read, so API details (custom base URL, tool calling, streaming) must be confirmed before choosing.

| Package | Works here | Notes |
|---|---|---|
| `dart_openai` | 8.0.0 (2026-08) | Deps: http, http_parser, fetch_client. 576 likes. Leading candidate. |
| `openai_dart` | 0.4.0 only (2024-07) | Latest (14.0.0) needs Dart 3.12. |
| `langchain` + `langchain_openai` | 0.7.4 / 0.7.0 (2024-07) | Latest needs Dart 3.9. Heavy, old. |
| `openai_core` | 0.10.2 (2025-10) | 10 likes; lists `test` as a runtime dependency. |
| plain `http` + own code | n/a | `http` is already in the lockfile as a transitive dependency. Streaming (SSE) and tool-call parsing would be our code. |
| `mcp_dart` | 2.2.2 | MCP client/server in Dart, for the later MCP idea only. |
| `dartantic_ai`, `dart_mcp`, `mcp_client` | none | Need Dart 3.7 to 3.10. |
| `flutter_secure_storage` | to check | Needed for the key. Not yet probed. |

Decision to make at planning time: `dart_openai` versus plain `http`. Tie-breaker: whichever cleanly supports a custom base URL, tool calls and streaming on self-hosted servers without extra baggage.

## Design sketch

1. **Config:** `lib/struct/aiConfig.dart` (enable flags, base URL, model in settings; key in secure storage), and an "AI" section in Settings built from `SettingsContainer*` rows.
2. **Client:** `lib/struct/aiClient.dart`: `chat(messages, {tools, jsonSchema, stream})`, timeouts, retry with backoff, clear error types shown through `openSnackbar`.
3. **Tools:** `lib/struct/aiTools.dart`: a registry of `{name, description, JSON schema, handler}`. Handlers wrap existing `FinanceDatabase` reads and return computed, labelled results, never raw tables.
4. **Activity log:** a local, capped log of requests and responses with the key and sensitive fields redacted, viewable in Settings.
5. **Switches:** one enable flag per consumer, plus a master switch.

## Left to the builder

Exact client API, retry numbers, log size and retention, redaction rules, settings wording, how errors are shown.

## Open questions

- Is the activity log stored in the database (backed up) or kept in memory and a local file only? Default: local file, not backed up.
- Allow plain `http://` for private addresses (default in the suggestions doc: yes, with a warning).

## Decisions made while building (2026-12-21)

- **Client:** plain `http` (already in the lockfile, now a direct dependency), not `dart_openai`. Custom base URL, JSON-schema output, tool calls, retries and SSE streaming are about 250 lines in `lib/struct/aiClient.dart` and need no extra baggage. Streaming yields text only; use `aiChat()` when tools are needed.
- **Key storage:** `flutter_secure_storage` 9.2.x (Android encrypted shared preferences). 10.x also fits Dart 3.6 but was not probed against the pinned Gradle chain.
- **Activity log:** a capped local file (`aiActivityLog.json`, 200 entries) in the app support directory, not in the database, so Drive backups never carry it. Headers are never logged and the API key is redacted from payloads.
- **Plain `http://`:** allowed; the settings screen shows a warning while the URL starts with `http://`. Android blocks cleartext traffic by default, so the manifest sets `usesCleartextTraffic="true"` (found while testing a local gateway from an emulator). Everything else the app calls uses https, so in practice it only affects the address the user types.
- **Switches:** master `aiEnabled` plus `aiAllowSuggestions` and `aiAllowChat`, all off by default. `aiFeatureAllowed(feature)` is checked inside `aiChat()`/`aiChatStream()`, so a consumer cannot skip it.
- **Tools:** `lib/struct/aiTools.dart` has the registry and the runner only. The read-only tools themselves belong to the chat feature.
- **Verified:** 10 unit tests with a mocked HTTP client (`test/aiClient_test.dart`), analyzer clean on the new files, debug build compiles with the new plugin. Not verified: a real server, the settings screen on a device.

