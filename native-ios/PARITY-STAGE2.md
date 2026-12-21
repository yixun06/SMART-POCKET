# Stage 2A: Lazy entry (partial)

Source reviewed at Flutter commit `702f2c1`; no Flutter checkout was changed. Stage 1 baseline is `81c0e68`.

## Original rules

- `lib/core/utils/constants.dart` (`LazyModeConfig`) selects `daily_use` for expenses, `savings` for income, and at most 10 split accounts.
- `lib/data/services/lazy_mode_allocation_service.dart` consumes positive balances in the selected tag, then savings only if `lazyAllowSavingsFallback` is true. Insufficient funds returns a failure and an empty allocation. Income deposits in the primary savings account, or the first savings account if no primary exists; missing savings fails. Investment accounts are excluded.
- `lib/data/services/account_service.dart` (`getAccountsByTag`) orders primary first, then creation time, then document ID. Stage 1 has neither original creation time nor original primary flags. Native preserves existing array order for equal priority and defaults primary to false; this is an explicit approximation, not verified original ordering. Stage 2B1 adds a primary editor and timestamps for newly created accounts.
- `lib/presentation/views/transaction/add_transaction_page.dart` sends no user category in quick entry. `lib/application/controllers/transaction_controller.dart` uses the allocation tag as category ID (`daily_use` or `savings`). These are allocation tags, not the detailed expense category. `lib/data/services/transaction_service.dart` stores splits as one transaction and checks balances atomically.
- `lib/application/controllers/config_controller.dart` and `lib/data/services/account_service.dart` contain mode switching and conditional virtual-account replacement. Its account consolidation and detailed-mode reconfirmation are not implemented in native. The existing native switch only changes presentation; it does not migrate accounts. Original account replacement and historical references require further analysis before implementing without losing ledger history.

## Native implementation and limits

Lazy quick entry uses the shared ledger, integer cents, one stable transaction ID and persisted account splits. Failed allocation leaves the ledger unchanged. Stage 1 v2 state is decoded and copied to v3; v2 bytes are retained. Invalid stored state is not replaced. Existing entries and account IDs are retained. The v3 representation adds optional split and primary fields; it is not safe to write v3 data with an older app version.

Stage 2B1 adds the native fallback setting, account priority controls, timestamps for new accounts, and a fallback warning; see the Stage 2B1 section below. Original creation times remain unavailable for migrated preview accounts. Editing an existing split uses the existing detailed editor and replaces its allocation with the chosen account, as the Flutter transaction edit path does. Mode migration, mode state reconciliation between both switch screens, and preservation of history through consolidation remain outstanding. Stage 2A is **not complete**.

## Verification

Synthetic domain tests cover primary priority, split deductions, savings fallback, investment exclusion, insufficient funds without mutation, income, and retained Stage 1 bytes and IDs. A synthetic UI test covers a successful quick expense and insufficient-funds alert. These tests have been added but require Mac CI: Windows has no Xcode/Swift toolchain here. No simulator, device, Firebase, real data, signing or installation was used. Run the existing Stage 1 suite together with these tests on Mac before considering the changes verified.


## Stage 2B1: settings and account priority

Native stores the Lazy Savings fallback setting with the ledger in v4; missing setting defaults to false. Expense uses positive Daily Use balances first and Savings only when enabled, with a maximum of 10 splits; income goes to the first eligible Savings account. Investment is excluded. The quick-entry warning is computed from the same allocation as saving. The settings toggle and account editor operate on the same persisted state. Selecting a primary clears other primary flags in the same tag; changing a tag with primary selected also makes that account primary in the new tag. This exclusivity is an explicit native requirement: the original `setPrimaryAccount` only sets the selected flag and does not clear other flags.

Ordering is primary first, then creation time in milliseconds ascending, then ID ascending as in Flutter `getAccountsByTag` at 702f2c1. Old native accounts have no creation time: their existing array order is retained, and they precede timestamped accounts. New native accounts receive a real creation time and UUID; ties use ID. No historical timestamps are fabricated.

V3 bytes and entries are retained untouched; v4 is written only after validation. Invalid v4 or v3 prevents loading and invalid v4 is never replaced by save. Existing v2 and v1 migration remains available. Mode switching and any account consolidation remain separate and are not implemented here. No original remote settings or real data were imported. Windows cannot run Xcode; new domain and UI behavior require Mac CI and simulator accessibility/appearance verification.

## Stage 2B1 CI crash investigation

At af63c5a, compile run 50737442388 and simulator run 50737442384 failed in SwiftDriver with an Xcode build-system service crash and no source diagnostic; testing was cancelled before execution. The compile used Xcode 26.6 (17F113), the same version as green Stage 2A compile run 50734219183. Both the green compile and green simulator run 50734219182 used explicit-module-build, as did the failing runs. This does not establish a scanning failure or a source-level cause; no crash stack is available in the inspected logs.

As a hypothesis-driven mitigation, primary-change detection and account ordering now use explicitly typed helpers, and fallback warning inspection uses simple loops after the same preview allocation. Ordering, primary selection, migration and actual allocation are intended to remain unchanged. Failure-only CI steps collect matching build-service crash reports if macOS produces them. No build setting or test selection was changed. The mitigation is unverified until both Mac workflows run again with all Stage 1, 2A and 2B1 tests; a passing run would not by itself prove the original root cause.

Subsequent runs 50741701091 and 50741701098, with explicit modules temporarily disabled for diagnosis, exposed the source error in a malformed JSON byte array: `PocketSecondary.swift:338:62: error: invalid UTF-8 found in source file`. The account primary label contained a single CP1252 middle-dot byte `0xB7`, which is invalid UTF-8. It is now expressed as the Swift escape `\u{00B7}`, preserving the displayed character. Both preview workflows strictly decode native Swift sources before invoking Xcode and have returned to the original explicit-module configuration. The earlier build-service crashes are not independently proven to have the same cause. Mac CI must still verify the build and tests.
