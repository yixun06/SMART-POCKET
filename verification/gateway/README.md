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
