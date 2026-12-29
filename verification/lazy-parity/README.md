# Actual Flutter legacy Lazy/Detailed behavior — synthetic source proof

Run with Dart 3.9.2:
    python3 verification/lazy-parity/generate.py /tmp/smart-pocket-parity.dart
    dart /tmp/smart-pocket-parity.dart

The generator copies the exact checked-in LazyModeAllocationService methods,
AccountService.getAccountsByTag/getPrimaryAccountByTag and ConfigController
mapping/migration methods into a Dart test script. Only I/O and class context
are synthetic stubs, not the logic. It exercises genuine source algorithm output;
not an actual Firestore SDK/network test. Original services are unchanged.

Observed:
- Expense: daily_use first; primary then created_at ascending then ID ascending;
  up to ten balance-positive accounts. Savings is fallback only when user
  settings enable it; no partial allocation on failure. Income defaults to
  savings, preference primary else first sorted account. Both exclude
  type/kind investment; not is_liquid or is_virtual. Floating-point source
  tested with 0.10+0.20 and cent conversion; production must use exact cents
  while preserving order and total, not re-run stale plans without confirmation.
- Detailed-to-Lazy maps a Shortcut's default account to the virtual pool ID,
  retains detailedDefaultAccountId, sets defaultPoolTag. Lazy-to-Detailed
  flags default shortcuts for explicit reconfirmation. These are routing
  sentinels where detailed accounts exist.
- Standalone Lazy-to-Detailed migration with no non-lazy_/virtual_ IDs instead
  creates three persisted is_virtual=true account documents containing actual
  aggregate balances. This differs fundamentally from routing-only sentinels.
  A mixed account collection suppresses the migration. Original eligibility
  filter does not exclude is_virtual, and can select virtual even if real
  detailed accounts exist. Must classify this before any production migration.
- Source spreads stored account fields after the document ID; malformed _id
  can override real ID. The prototype must validate IDs, not copy this flaw.
- Account creation tag _validatedTag accepts only normalized daily_use/savings/
  investment. Shortcut pool tags and sentinel combinations need their own
  compatibility rules. Investment valuation uses adjustment/P&L as reviewed;
  original transfer service itself does not forbid investment account IDs.
  UI and owner-approved business behavior must be resolved before applying
  blanket exclusions. Do not convert virtual funds or modify historical
  transaction references automatically. No real account data read.

15 source algorithm cases verified on synthetic data, including known legacy
risk cases; passing a risk-reproduction assertion is not proof it is safe.
The real source also rejects exact RM0.80 from RM0.10 + RM0.70 due to binary floating residue. The separate pure reviewed integer-cent candidate in functions/reviewed_allocation.js preserves ordering/defaults and cap, fixes that case, refuses mixed ledgers and non-canonical IDs. It is not wired to the gateway or any client and requires the standalone/mixed account migration business decision and trusted service transaction integration before use.

## PO-approved compatible + Review rules
The candidate gateway now classifies accounts inside owner-scoped transactions.
True standalone legacy IDs (lazy_*_primary and the three known virtual pools)
remain persisted entity balances with their old IDs. In detailed ledgers, known
zero-balance legacy pool rows are routing-only and never mutate or count as
entities. A funded legacy row together with any actual detailed entity yields
mixedLedgerReview: no sum, preview or posting; no merge/delete/normalization.
An unknown virtual prefix or mismatched document identity also fails closed.
Opening a new detailed account in a standalone ledger requires maintenance
review, rather than silently mixing the two. Ordinary transfers may fund an
investment account as the original UI allows, but investment cannot be a new
ordinary source; reversing an existing valid transfer is correction only.
Valuation remains explicit. Asset total derives from classified entity balances;
old asset_profiles.total_asset remains a cache and cannot be another balance.

Lazy preview computes integers with exact source ordering, primary, optional
owner-settings savings fallback and 10-account cap. Submit recomputes in a
trusted transaction and compares exact mode, order, warnings and every
allocated amount; if any change, fail allocationChanged and require review.
It creates one ledger row and receipt with the actual entity effects only.
The shortcut virtual pool token is validated as routing metadata, not balance;
real detailed destination is retained, and legacy detailed sentinels require
reconfirmation. No live production installation, rules or data change.