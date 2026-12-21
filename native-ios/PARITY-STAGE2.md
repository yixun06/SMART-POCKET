# Stage 2A: Lazy entry (partial)

Source reviewed at Flutter commit `702f2c1`; no Flutter checkout was changed. Stage 1 baseline is `81c0e68`.

## Original rules

- `lib/core/utils/constants.dart` (`LazyModeConfig`) selects `daily_use` for expenses, `savings` for income, and at most 10 split accounts.
- `lib/data/services/lazy_mode_allocation_service.dart` consumes positive balances in the selected tag, then savings only if `lazyAllowSavingsFallback` is true. Insufficient funds returns a failure and an empty allocation. Income deposits in the primary savings account, or the first savings account if no primary exists; missing savings fails. Investment accounts are excluded.
- `lib/data/services/account_service.dart` (`getAccountsByTag`) orders primary first, then creation time, then document ID. Stage 1 has neither original creation time nor original primary flags. Native preserves existing array order for equal priority and defaults primary to false; this is an explicit approximation, not verified original ordering. New optional primary metadata can be decoded, but there is no primary editor yet.
- `lib/presentation/views/transaction/add_transaction_page.dart` sends no user category in quick entry. `lib/application/controllers/transaction_controller.dart` uses the allocation tag as category ID (`daily_use` or `savings`). These are allocation tags, not the detailed expense category. `lib/data/services/transaction_service.dart` stores splits as one transaction and checks balances atomically.
- `lib/application/controllers/config_controller.dart` and `lib/data/services/account_service.dart` contain mode switching and conditional virtual-account replacement. Its account consolidation and detailed-mode reconfirmation are not implemented in native. The existing native switch only changes presentation; it does not migrate accounts. Original account replacement and historical references require further analysis before implementing without losing ledger history.

## Native implementation and limits

Lazy quick entry uses the shared ledger, integer cents, one stable transaction ID and persisted account splits. Failed allocation leaves the ledger unchanged. Stage 1 v2 state is decoded and copied to v3; v2 bytes are retained. Invalid stored state is not replaced. Existing entries and account IDs are retained. The v3 representation adds optional split and primary fields; it is not safe to write v3 data with an older app version.

Savings fallback is implemented in the domain but the current UI always leaves it disabled; the original setting has not been migrated or exposed. Account creation time is unavailable, and the original tie-break cannot be reproduced for migrated accounts. Lazy allocation preview and fallback warnings are not implemented. Editing an existing split uses the existing detailed editor and replaces its allocation with the chosen account, as the Flutter transaction edit path does. Mode migration, mode state reconciliation between both switch screens, and preservation of history through consolidation remain outstanding. Stage 2A is **not complete**.

## Verification

Synthetic domain tests cover primary priority, split deductions, savings fallback, investment exclusion, insufficient funds without mutation, income, and retained Stage 1 bytes and IDs. A synthetic UI test covers a successful quick expense and insufficient-funds alert. These tests have been added but require Mac CI: Windows has no Xcode/Swift toolchain here. No simulator, device, Firebase, real data, signing or installation was used. Run the existing Stage 1 suite together with these tests on Mac before considering the changes verified.
