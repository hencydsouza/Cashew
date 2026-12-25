# Credit card support (notes, not yet brainstormed)

Status: first version built on `feat/suggestion-inbox-tools` (5.4.4+437, schema 49), limited to what the owner asked for. The rest is still notes; the design conversation has not happened.

## Built (2026-12-25)

- An account can be switched to "Credit card" on the account screen, with last 4 digits, issuing bank, network, credit limit, statement day and due day. Columns on `Wallets`: `walletType` ("creditCard" or null), `cardLast4`, `cardBank`, `cardNetwork`, `creditLimit`, `statementDay`, `dueDay`. Only the last four digits typed are kept.
- Payment suggestions: a message carrying a card's digits is put on that card account before the model's guess is used (`walletForCardDigits`); the card endings are also sent to the model with the account list.
- A card bill suggestion offers "Add as transfer" (bank account to card, two paired transactions like the app's own transfer) when both accounts are clear (`cardBillTransfer`).
- Checks: unit tests for the matching and the transfer pair; the migration 48 to 49 ran on a phone. The card fields screen and "Add as transfer" were not opened on a phone.
- Not built: statement balance, available credit and utilisation, due-date reminders, pay-bill flow outside suggestions, interest, EMIs. The limit and the two days are stored but nothing reads them yet.

## What the app has today

- Wallets (accounts) have a name, color, icon, currency and display settings. No type, credit limit, statement date, due date or APR (`Wallets` in `database/tables.dart`).
- "Credit" and "debt" are IOU types (money lent and borrowed), not credit cards (`TransactionSpecialType`, `ObjectiveType.loan`).
- Recurring and upcoming transactions exist, with mark-as-paid and notifications. Transfers between accounts exist through paired transactions.
- The English translations contain unused keys ("Credit Limit", "Credit Payment", "Next Payment Due"), probably upstream leftovers. There is a "credit card" icon in the icon list.

## Workaround today

A "Visa" account with expenses logged on it, a manual transfer from the bank each month, and a repeating reminder for the due date.

## Rough scope ideas to brainstorm

- A wallet type (cash, bank, credit card) with credit limit, statement day and due day.
- Statement balance computed from the charges in each cycle, plus available credit and utilization.
- A pay-bill flow: a transfer from a bank account prefilled with the statement amount.
- Due-date reminders.
- Optional later: interest and fee transactions, EMI or installment tracking.

## Touchpoints

- Wallet schema change on a synced table: drift migration, sync logs, backups (`pecan-drift-database`, `pecan-sync-backup`).
- AI suggestions: the account hint mapping can point at a card wallet ("card ending 1234").
- UI: accounts page, add-wallet page, upcoming transactions.

## Open questions

Multiple cards? Statement cycles that do not match calendar months? Refunds and cashback? Do we model EMIs? Do we compute interest or only track what the user enters?

## Which card a payment was made with (owner request, 2026-12-24)

The owner wants a payment suggestion to say which credit card it was made with.

- Already there (payment suggestions): each suggestion stores the account hint from the message (card ending digits, "UPI", "card") in `PaymentSuggestions.accountHint`, and the account the user picks for a hint is reused for later messages with the same hint. So one account per card works today, after the first pick.
- To add with this feature: a "card ending" (last 4 digits) field on a card account, so a message is matched to the right card from the first time, with no pick needed. Send the endings to the model with the account list, and match locally on the digits before falling back to the model's guess.
- To decide when brainstorming: several cards on one bank, add-on cards, and cards whose messages show no digits.

## Card bill payments (owner request, 2026-12-24)

Payment suggestions already mark a message as a card bill payment and keep it out of one-tap Add. This feature should turn it into a transfer from the bank account to the card account (one paired transaction), and collapse the two messages a bill payment produces (the bank's debit and the card's "payment received") into that one transfer.

## Card details taken when a card account is created (owner request, 2026-12-24)

When the user creates a credit card account, the form asks for the card's details, so payments can be matched to it and the card features have what they need.

- Ask for: last 4 digits, issuing bank, network (Visa, Mastercard, RuPay, Amex), credit limit, statement day, due day.
- Never ask for or store the full card number, expiry date or CVV. The whole database is uploaded in Drive backups and sent in sync, and none of those are needed to match a message.
- The last 4 digits and bank are what payment suggestions use to pick the card (section above).
