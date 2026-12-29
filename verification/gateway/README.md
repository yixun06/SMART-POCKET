# Gateway-only demonstration (NOT a deployment configuration)

This exact file is **not** firebase.json or firestore.rules from the production app.
It runs exclusively in the isolated demo project; Flutter currently depends on
legacy direct writes, so activation before migrating and distributing compatible
clients would break their normal operation.

Why gateway: Firestore rules have bounded document accesses and no loops over
arbitrary affected accounts. A general expense or transfer can involve multiple
accounts and both old/new effects, immutable receipts, category/owner lookup,
cross-device recurrence, undo, and account changes. A receipt by itself cannot
prove every direct owner write was a correct posting, nor exclude extra writes
to unrelated docs. Client transaction correctness is not service-side
authorization; getAfter predicates for specific documents cannot establish the
entire arbitrary write set. The original owner-only wildcard also bypasses
receipt write-once rules if not explicitly excluded. For these reasons we do
not certify a permissive client-write ruleset.

The tested design closes every financial client write path and denies direct
receipt create/update/delete/list; users can only read their own expected
collections (or exact receipts) with the existing narrowly-scoped icon write
exception. A trusted callable/function gateway with Firebase verified UID
must check payload shape/size/operation ID, schema, current expected revision,
category/account owner/type, integer-cent posting effects and durable immutable
receipt inside a single SDK transaction. It must own the account creation,
categories, budget, recurring/undo/adjustments and maintenance-only backup/
restore commands too. Admin bypass is not authentication by itself; the
callable's server code is the enforcement point. The emulator proof uses an
emulator-only service bypass to show the distinction, not a shipped function.

No live rule deployment, actual SDK write enablement, or new database.
Production rollout requires staged Flutter/Web/native release, force/guide
outdated clients off write routes before changing rules, disable old pending
writes/retries (they will fail authorization, not silently replay), export and
retain snapshots, test all commands on emulator, approved maintenance window.
Roll back by disabling gateway writes and keeping reads; do not remove posted
records or receipts. Do not reopen broad client writes as rollback.

## Demo callable candidate

The emulator-only submitLedgerCommand callable uses Firebase Auth UID from the
verified callable request, explicit exact-payload/amount/category/account validation,
canonical SHA-256 receipt, same Firebase Admin SDK transaction for receipt/transaction/
every affected account, vetoes stale or legacy revisions and insufficient balance,
and preserves unknown transaction fields. It returns only replay/accepted status.
Both runtime and integration tests are fixed to demo project / loopback hosts.
Tests exercise actual callable HTTP protocol with emulator-issued ID tokens,
duplicate concurrent submissions, transfer and split, edit and delete,
unknown fields, direct write bypass, same digest and cross-account rejection.
No other command routes are implemented or production-enabled. All clients must be
coordinated before migrating rules; authenticating an owner is not a substitute
for validating every allowed command. Future deployment requires explicit billing
decision and separate user approval.

## Approved category and account rules (additional demo callable)
- Archive retains every category ID and historical transaction and blocks future new
  postings to the archived ID. Delete only if no transaction, shortcut, or recurring
  reference is found. Reassign only to a non-archived same-type category belonging
  to the owner, preserves all balances/unknown fields, and retains the old category
  as archived. Existing transaction revisions are advanced so stale editors fail.
- Reassignment is capped at 100 distinct referenced records per atomic command.
  More records fail with boundedMaintenanceRequired before any changes. A larger
  migration must explicitly freeze source/target category usage, provide stable
  operation/batch receipts and durable progress, and alter only category links.
  It must not change money or delete transactions.
- Explicit Opening creates a new account and trace; no rewriting existing account.
  Adjustment and investment valuation require the exact reviewed balance revision
  as well as value. Adjustment creates a compatible Flutter adjustment row with
  signed delta; investment also creates a compatible P/L entry. No direct balance
  patch. Receipts are immutable and atomic with the effects. Account and transaction
  unknown attributes remain intact. Legacy missing revisions fail closed for
  correction until an explicit migration baseline is agreed.
- Budget and Shortcut have separate metadata-only commands with exact fields, amount/type/category/owner and expected mutation revision checks. No ledger effects. Recurring, full account/profile metadata and maintenance restore still need dedicated command contracts and coordinated client rollout.

## Recurrence proof: approved Malaysia business date
The trusted server validates Asia/Kuala_Lumpur dates and derives a stable
occurrence receipt and transaction id from plan ID and day; schedule version
is only the expected revision. Each occurrence's actual balance changes, row,
execution status, next due cursor and receipt are one transaction. Concurrent
devices and retries return the same receipt, and editing a completed plan on
the same day cannot trigger a second posting. Future dates are server-rejected;
a reviewed overdue occurrence may be posted once per distinct business date.
Edits cannot silently advance an overdue pending occurrence. All existing
legacy schedules need explicit reviewed baseline and legacy execution
reconciliation, including a check for old receipts even if status failed.
No automatic re-computation of old records. Named time zone calculations
and midnight/leap/travel tests are synthetic. Old Flutter and iOS clients
remain unchanged; designated single platform continues until staged rollout.
## Account lifecycle proof (approved)
Funded account cannot vanish; explicit balance correction/transfer/valuation is
required to zero it. Archive preserves the account document ID, name/history
and zero balance, and excludes it from all new account effects, including Lazy,
recurrence and shortcut targeting. Previously confirmed receipts replay safely
without writing. Physical delete checks zero and expected balance revision,
bounded scan of transaction source/target/split, shortcut defaults, recurring
and investment P/L references. More than 1000 records in any collection requires
maintenance review, not assumed absence. Legacy standalone identity is never
deleted; no live ledger normalization. Direct client account writes/deletes
remain denied by candidate demo rules.
## Maintenance-only backup/restore design (approved, read-only proof)
Schema 3 manifest uses an owner-bound, bounded read-only Firestore transaction
for accounts, transactions, categories, budget, shortcut/profile/investment,
recurrence/notifications, immutable receipts, and owned native icon references.
Hash covers canonical payload and counts; preview returns only hash, counts,
issues and non-mixed derived totals, no raw ledger/receipt/icon data. Legacy
schema 2 lacks receipt/snapshot/asset evidence and defaults Review. Dry-run
validates exact collection/document IDs, owner, cent amounts, relationships,
digest and live retained receipt/icon inventory. Missing current receipt/icon
is Review; a different immutable receipt is a conflict. Existing historical
relationships or unreviewed revisions are marked Review, not reconstructed.
No backup restore/write endpoint is present.

Maintainability and restore protocol: a full consistent snapshot beyond the
bounded read transaction requires a verified server-side write freeze, not
sequential client reads. Before a real maintenance restore, distribute gateway
clients, reject legacy queued writes, freeze all writes and maintenance-
affected reads (UI shows maintenance), verify a separate source rollback
manifest and target hash/owner, explicit approval and lease. More than one
Firestore transaction requires a durable per-operation journal of bounded
100-entry batches with verified before/after content hashes. Every batch's
changes and immutable receipt must commit together, then read-back/verify.
Uncertain receipt must be checked before retry; unrelated change stops in
Review. Rollback traverses only proven committed batches in reverse, verifies
current after-image first, and releases maintenance only when full original
hash matches. The pure maintenance simulator exercises 250 synthetic records,
interruption before/after applies and rollback, replay, stale source/lease and
conflict hold. It is not a Firestore restore implementation. Existing native
local backup restore remains separate; no live production configuration or data.