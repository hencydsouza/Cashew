# AI payment suggestions from SMS and notifications

Status: design approved by the owner ("fine fine"). First version built 2026-12-24 on `feat/payment-suggestions`, unit-tested only (see "Built so far" at the end). Date: 2026-12-18. Platform: Android only.

Depends on the shared AI layer in `2026-12-18-ai-foundation-design.md`: the OpenAI-compatible client, the AI settings screen and the secure key storage described under "AI call" and "Configuration" below are built once there and used here.

## Intent and why

Today the owner pays with GPay (UPI) and then adds each payment to the budgeting app by hand. They want Pecan to notice payments on its own and offer them as **suggested transactions** that they review, so logging a payment becomes one tap instead of re-typing it.

An AI model reads the message text and fills in the transaction (amount, a title, a category from the user's own categories, wallet, date, expense or income). The AI should get better for this user over time by remembering what they accepted and corrected. Nothing is ever added without the user pressing a button.

## Goals

- Detect payment messages from two sources: the SMS inbox (including a catch-up scan of past messages) and live notifications (GPay, bank apps, the SMS app).
- Turn each payment message into a suggestion using any OpenAI-compatible API, so hosted models and self-hosted servers both work.
- Show suggestions in an inbox where the user can accept, edit then add, or dismiss them.
- Learn from the user's choices (merchant to title and category, account hint to wallet) without training a model.
- Keep payment data private: filter locally, send only what is needed to the endpoint the user chose.

## Non-goals

- No automatic adding of transactions, ever.
- No iOS support, no Play Store compliance work (the app ships as a sideloaded APK).
- No model training or fine-tuning, and no server operated by us.
- No credit card bill, statement or limit logic. That is a separate feature (see "Related work").
- No replacement of the existing template-based scanner. It keeps working as it does today.

## Anti-goals (failure even if it technically works)

- Sending OTPs, chats, promos or any non-payment message to the AI.
- Storing or backing up the API key where settings or the database backup would carry it to Google Drive or other devices.
- Creating the same payment twice as suggestions (for example the GPay notification and the bank SMS for one payment).
- Silently dropping a message because the AI endpoint was down.
- Becoming slow or battery hungry at app start.

## Constraints

- Flutter 3.19.6 with the pinned Gradle 7.5, AGP 7.3.1 and Kotlin 1.9.0 chain. New dependencies must resolve and compile on it.
- Settings are stored in one map that is copied into the database and uploaded in Drive backups (`backupSettings()` in `struct/settings.dart`). Secrets must not be added to it.
- The whole SQLite file is uploaded in backups, so any table added also ends up in backups.
- Enum values stored in the database are persisted by index and must only be appended (`MethodAdded` in `database/tables.dart`).
- A schema change needs the full drift procedure (bump `schemaVersionGlobal` from 46, schema dump, `schema_versions.dart`, a `fromXToY` step). Project conventions are in `.agents/skills/pecan-*`.
- Pecan is GPL-3.0. Code ported from GPL-3.0 or MIT projects is license-compatible. Reuse from other licenses must be checked first.

## What exists today (recon)

- `pages/autoTransactionsPageEmail.dart` has notification scanning (`notification_listener_service`, setting `notificationScanning`) and Gmail scanning. Both match user-written scanner templates (`ScannerTemplates` table: contains text plus before/after snippets for title and amount). A match opens `AddTransactionPage` prefilled. It has no pending list, no built-in formats, no debit versus credit detection, and no dedupe.
- The Gmail path (`parseEmailsInBackground`) reads the newest N emails (default 10) on app start through the Gmail API using the existing Google sign-in, matches templates, and **adds the transaction automatically** when the title already maps to a known category (otherwise it skips the email). It marks the email read and remembers processed ids in settings (`EmailAutoTransactions-emailsParsed`). This conflicts with the "suggest only" rule, so it is left unchanged here.
- `getSimilarAssociatedTitles` and the `AssociatedTitles` table already map titles to categories and are used when adding transactions.
- `MethodAdded` records how a transaction was created (email, shared, csv, preview, appLink).
- No HTTP client dependency, no secure storage dependency, no SMS dependency exist in `pubspec.yaml`.

## Approaches considered

1. **A. Own catch-up reader:** a small native Kotlin reader for the SMS inbox, scanned whenever the app opens, plus the existing notification listener. Most control, most native code to maintain.
2. **B. Live native listeners:** Kotlin broadcast receiver and notification service that queue messages even when the app is closed. Most automatic, most native code, and sensitive to phone makers killing background apps.
3. **C. SMS plugin from pub.dev (chosen):** `another_telephony` 0.4.1 (Kotlin, published 2025-04) gives both a date-filtered inbox read (`getInboxSms`) and incoming SMS listening, in one dependency. It resolves against the current dependency set in a dry run. Not yet verified: that it compiles on AGP 7.3.1 and how its background receiver behaves on the owner's phone.

Why C: least code, covers both needs. Why not A or B first: more native code for a capability a plugin already provides. If C fails to compile or misbehaves, fall back to A, using `flutter_sms_inbox` 1.0.5 (inbox only, plus `permission_handler`) or a small custom reader.

The owner chose C first, and A only if C is not viable.

## Design (decisions as made)

### Sources
The pipeline is source-agnostic: every source hands the same record to it (source, source message id, sender, text, received time), and every record ends as a suggestion. The owner's rule: read messages from any source and make a suggestion, never a duplicate.
- **SMS inbox catch-up** is the backbone: on app start and resume, read inbox messages newer than the last scan timestamp, with a cooldown so it does not run on every resume. First enable runs a backfill over a user-visible window.
- **Live SMS** via the plugin's incoming listener while the app is running.
- **Notifications** via the existing notification listener (GPay, bank apps, the SMS app).
- **Email (Gmail)** via the existing Gmail client and sign-in: read-only access, scanning recent emails for bank alert mails. The suggestions flow does not mark mail read or change the mailbox. The existing template email scanner stays as it is for users who do not enable AI suggestions. When AI suggestions are on, email goes through suggestions and the old auto-add is not used.
- **Each source avoids re-reading the same message** with its own id (SMS row id plus date, Gmail message id, notification key). Across sources, the payment's reference id (UPI reference number, when present in the text) is the main dedupe key.
- Permissions requested only on opt-in: `READ_SMS` and `RECEIVE_SMS`. The plugin's added `ACCESS_COARSE_LOCATION` is removed in the app manifest. The feature is off by default.

### Local prefilter (privacy)
Before anything is sent, a local filter keeps only payment-looking messages (currency symbols or words, debit/credit/paid/UPI words, plausible senders) and always drops OTPs and "do not share" messages. This applies equally to hosted and self-hosted endpoints.

### AI call
- Any OpenAI-compatible endpoint: `POST {baseUrl}/chat/completions`, JSON output requested, one message per call, bounded timeout, sequential processing with a per-run cap.
- Input: the message text, sender, received time, the user's category list with ids, wallet names, and a few learned examples.
- Output fields: is it a payment, amount, currency, direction (expense or income), title, merchant, category id from the supplied list, wallet id from the supplied list (or none), account hint (such as last 4 digits or the words UPI, card, cash), date, reference id if present, confidence.
- Failures leave the message queued for retry with a visible status. They never drop it.

### Configuration
A new "AI" section in Settings: enable toggle, base URL, model, API key, test connection button, a plain-language note on what is sent.
- **API key** is stored in the Android Keystore through `flutter_secure_storage` (new dependency), on this device only, never in `appStateSettings`, never in a backup. After a restore the user re-enters it.
- **Base URL and model** are normal settings and may sync.

### Data
A new drift table for suggestions (pending, accepted, dismissed, failed) holding sender, source, received time, parsed fields, a dedupe key, status, and the raw message text only while the message is still waiting to be parsed. The raw text is cleared once parsing succeeds. The table is device-local and is not part of sync. A new `MethodAdded` value is appended at the end for transactions created from a suggestion.

### Suggestions inbox (UI)
A page listing pending suggestions, reachable from a prompt on the home screen when any exist and from Settings. Each card shows amount, title, category, wallet, source and time, with Add, Edit and Dismiss. Edit opens the existing `AddTransactionPage` prefilled. Built with the house widgets (`PageFramework`, `Tappable`, `TextFont`, `openSnackbar`).

```
Suggested
+------------------------------+
| Rs 450  Swiggy        Food   |
| GPay  Paid  today 1:42 pm    |
| [Edit]  [Add]  [Dismiss]     |
+------------------------------+
```

### Dedupe
Dedupe key is the UPI reference number when present, otherwise amount plus payee plus a short time window. A GPay notification and the bank SMS for the same payment collapse into one suggestion. A suggestion that closely matches an existing transaction is marked "possible duplicate" rather than hidden.

### Learning
No training. When the user accepts or edits a suggestion, the final merchant, title, category and wallet are recorded: category through the existing associated-titles mechanism, and recent accepted or corrected suggestions are supplied to the AI as examples in later calls. An account hint is mapped to a wallet the first time the user picks one, and reused after that.

## Calls made after review (builder's call to tune)

These came out of the design review and are my decisions, not the owner's.

- **Backups carry the suggestions table.** Accepted. The table stores parsed fields only, which is no more sensitive than transactions already in the backup. Raw message text is kept only while a message still waits to be parsed, and is cleared on every final outcome: parsed, not a payment, dismissed, or failed after a fixed retry limit (suggested: 5 attempts over a few days). So a Drive backup can contain raw text only for a short pending window.
- **No extra tables for learning.** Accepted and corrected suggestions keep their parsed fields, and the learned examples and the account hint to wallet mapping are derived from them (the most recent accepted suggestion with the same hint decides the wallet). The only schema change is the suggestions table. No change to the wallets table.
- **Bad AI output** is validated. A category id not in the supplied list leaves the category empty and flagged. An unparseable amount marks the row failed (retried within the limit). Low confidence shows a "check this" badge. One-tap Add is only offered when amount, direction and category are all valid.
- **Wallet and currency.** With no matching account hint, the wallet defaults to the currently selected wallet and is shown on the card. If the returned currency differs from the wallet currency, the card is flagged and Add is replaced by Edit.
- **Dedupe.** When two sources collapse, the richer one wins (the one with a reference id and payee), keeping the earliest time. Without a reference id, two suggestions collapse when amount and direction match within 5 minutes and the payee text does not clearly differ. Otherwise both are kept and marked "possible duplicate". The same rules decide the "possible duplicate of an existing transaction" flag.
- **What is sent** to the endpoint is the message text plus the user's category names, wallet names and learned examples. The settings note lists all of these.

## Owner decisions and defaults

- **Payment mode is the wallet (account).** There is no separate payment-mode field and no schema change for it. The user keeps accounts such as "HDFC UPI", "SBI Credit Card", "Cash", and the AI picks the account from the user's wallet list, using cues in the message (UPI, card ending digits, ATM or cash, net banking). If nothing matches, the suggestion falls back to the selected wallet and shows it on the card so the user can change it. (Owner decision.) A quick "create this account" action from a suggestion is left to the builder and is not required for the first version.
- **Sources:** SMS and email, and any source feeding the same suggestions, de-duplicated by id. (Owner decision.)
- **Notification-only payments while the app is closed** are missed in the first version, because the notification listener only delivers while the app is alive. Bank SMS and email are caught on the next open. The pipeline accepts records from any source, so an always-on native receiver can be added later. (My default, owner may change.)
- **Endpoint URL:** HTTPS is required, except plain `http://` is allowed for private or local addresses (home-network self-hosting) with a visible warning. That needs a cleartext network setting in the app. (My default, owner may change.)
- **Phone brand and Android version** are needed at device-test time, because Android 13+ makes sideloaded apps unlock SMS and notification access by hand ("restricted settings") and some brands limit background work. Not a design blocker.

## Left to the builder

- Prompt wording and the JSON schema details.
- The keyword and sender lists for the prefilter, and how to keep them maintainable.
- Retry and backoff numbers, per-run cap, scan cooldown, and the default backfill window (suggested starting point: 30 days).
- Visual styling of the inbox and settings screens.
- How many learned examples to include per call.
- Whether to add a "new suggestion" notification (not in the first version).

## Verification plan

1. A short compile spike under the gg test lock: add `another_telephony` and confirm the debug build works on the pinned toolchain.
2. On a real phone: backfill, catch-up scan, live SMS receive, notification capture, and permission denial handling.
3. Unit tests for the prefilter, dedupe key, output parsing and the OpenAI-compatible client against a fake endpoint.
4. Manual check that the API key is absent from `userSettings`, the database file and a Drive backup export.

## Built so far (2026-12-24)

- Approach C holds: `another_telephony` 0.4.1 compiles on the pinned toolchain. Its location permission is removed in the manifest; only `READ_SMS` is added.
- Sources: SMS inbox catch-up on start and resume (30 day backfill, 2 minute cooldown, 20 messages per run) and notifications when notification access is already granted.
- Table `PaymentSuggestions` (schema 48), statuses waiting, pending, accepted, dismissed, failed, notPayment, duplicate.
- Credit card bill payments are marked (`kind` = "cardBill"), flagged on the card and never offered one-tap Add, because they are usually a transfer. Turning them into a real transfer belongs to the credit card feature.
- A message that says the payment repeats (autopay, mandate, renewal) is marked `kind` = "subscription": no one-tap Add, and Edit opens the add screen as a subscription. A payee paid a similar amount (within 15%) at a weekly, monthly or yearly interval at least twice before is marked the same way, unless a subscription for that name already exists (`recurringPeriod`). Matching is on the exact transaction name, so it only catches payees whose earlier payments kept the suggested title.
- A suggestion is flagged "possible duplicate" when a transaction of the same amount and direction already exists within a day (a payment entered by hand).
- A request the server calls invalid skips that message instead of stopping the run; it uses an attempt only when other messages got through.
- Run on a phone on 2026-12-24 (permission, 30 day scan, reading, inbox, error state). A UPI lookup API for merchant name and category was checked and ruled out: the resolve/validate APIs (Razorpay, Cashfree, PayU, PhonePe) are for licensed payment businesses, and NPCI has no public one.
- A server error leaves a message waiting and does not count as an attempt. Only an unusable reply counts (5 attempts).
- Not built: the Gmail source (blocked outside the code: upstream switched Gmail scanning off with the `emailScanning` setting, the read-only Gmail scope is a Google "restricted" scope, and the Gmail API has to be enabled in the Google Cloud project the app signs in with), live SMS while the app is open (the next resume catches it), `RECEIVE_SMS`.
- Known limit of the privacy filter: a real debit alert whose footer says "never share OTP" is dropped, because any OTP wording drops the message.

## Related work

Credit card support (card wallets, statements, bill payment) is a separate feature to brainstorm next. This feature leaves a hook for it: the account hint to wallet mapping can later point at a card wallet.
