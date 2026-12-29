# Shared command contract (Phase B foundation)

This isolated candidate implements the same deterministic planner in Dart and Swift. It deliberately **does not wire production posting** into either application's UI. Existing Flutter and native ledger data remain untouched.

## Contract and compatibility

- Existing Firestore account and transaction document IDs, category IDs, amount fields and timestamps remain authoritative. A verified owner UID authorizes the request. Map money to integer MYR minor units only for computation; preserve unknown Firestore fields and original document IDs when serializing a successful posting.
- A single stable operation ID is allocated when a draft is explicitly confirmed online. It is retained through a network failure. No silent resubmission with a newly generated ID.
- Inside one Firestore transaction, fetch the immutable operation receipt, the target transaction document, the impacted account documents and necessary category/owner evidence. A receipt for the same command is a no-op, a reused identifier with different command content is a conflict. A stale expected record (including its originally reviewed values and concurrency revision) is rejected, never overwritten.
- Apply delta = new posting effect minus old posting effect on each involved account. Validate all accounts before updating even one. Invalid amounts, missing accounts, and insufficient funds must leave all docs unchanged.
- Deletion must leave a durable immutable receipt; otherwise an old create retry could resurrect a transaction. A separate owner-scoped receipt collection is **proposed**, not enabled in production. The eventual receipt holds a canonical command digest and minimal operation metadata, not duplicated notes or raw backup content. The digest serialization and retention policy need acceptance. The fixture uses in-memory command values to compare semantics.
- Read service draft storage is not a ledger: offline drafts do not modify balances or post. Require connection and explicit human review of current data before online submission.
- A recurring operation requires deterministic identity (plan ID + scheduled local date + version); the original current Flutter implementation is the only designated executor until both clients use the same atomic receipt and transaction. Do not enable recurring posting in Swift beforehand.
- Cloud restore is maintenance-only. Before a restore, verify the same owner and immutable backup fingerprint, all referenced records and balances, then obtain explicit approval and exclusive writer lock. If the old Flutter restore is still reachable, it must be disabled during multi-client rollout; its current multi-batch clear-and-rebuild path is not safe concurrent restore.
- An old Flutter client that writes directly can bypass the new idempotency protocol. Do not enable shared writes in native until Flutter/Dart, web distribution and all writer paths are migrated to the command adapter, and receipt write-once plus ownership/integrity rules have been verified on emulator. No automatic merge of the previously imported local iPhone ledger.
- Keep legacy data readable, preserve current production backup and avoid irreversible schema migration. Rollout steps: emulator acceptance (including concurrency, retries after lost acknowledgments, edit/delete races, recurrence, malformed legacy data, account/category restrictions) -> read-only app -> explicit test owner dry run -> reviewed/approved compatible deployment of Flutter, iOS, and rules -> enable write flag. Roll back via disable shared posting; never remove posted transactions or receipt data as a rollback.
- Privacy: operational diagnostics contain categorized error/status and counts only, no user UID, account info, balances, notes, or full document values.

## Verified locally

Both pure planners run the same 13 synthetic vectors. The separate loopback-only Firestore REST integration exercises atomic receipt mechanics, not the production Swift/Dart adapter; real SDK adapters and full recurring/restore integration remain gated and unshipped.
