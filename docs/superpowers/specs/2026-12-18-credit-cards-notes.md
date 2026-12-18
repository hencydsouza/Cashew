# Credit card support (notes, not yet brainstormed)

Status: notes only. The owner decided it should be built; the design conversation has not happened.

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
