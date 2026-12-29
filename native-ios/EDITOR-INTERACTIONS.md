# Native editor controls · layout acceptance

Base: installed native UI/read-only candidate e5999bb9a86351e43abd8c33758222822613014b.
This is UI-only. Using an editor does not enable cloud writes.

| Surface | Interaction reviewed / implemented |
| --- | --- |
| Home and All Transactions | Keep tab Add, contextual shortcuts, grouped history and period/date filters. New and Edit Transaction now use top Cancel / Save in both modes; keyboard Done is not a second save. No bottom action covering date or note. |
| Detailed and quick entry | Short type selector, adaptive at accessibility sizes. Only favorite and selected categories on the form; “See all” opens a searchable, checked list. Source and destination open independent searchable account lists grouped by type, without repeating the current account. Existing eligibility, same-account guard, budget review and save callbacks are unchanged. |
| Accounts | Add/Edit Account share top Cancel / Save and opaque header. Changing account type still changes its provider catalog; bank, wallet, investment and cash retain their options. Provider chooser has search, group headings, checkmark, Other and custom name. Photos, PNG/JPG from Files and reset-to-default stay next to the draft icon. |
| Account adjustments, investment, allocation goals | Top Save (or Review before an investment change); existing balance constraints and the investment confirmation remain. Presets, account filtering, toggles and goal feedback remain next to what they affect. |
| Settings and categories | Profile and category editors use top Cancel / Save. Category management keeps search, Add, per-category edit and removal. Choosing a replacement uses a searchable list; final destructive confirmation explicitly names the category. Small settings choices (currency, appearance, operating mode etc.) remain contextual rather than a separate search screen. |
| Shortcuts and recurring | Add/edit use top Cancel / Save. Long category, account and destination menus use the common searchable selector and preserve optional Clear. Execute/Record is intentionally separate from saving the shortcut definition. Run due now and removal/reassignment confirmations remain explicit. |
| Stats/budgets/reports | Budget entry continues to use the system alert's Cancel / Save; report month/filter and share/export actions remain contextual, not generic Save buttons. |
| Authentication, live ledger, backup, import, PDF and files | Reviewed existing screen entry points. Keep sign-in/out, cloud draft controls, document pickers, destructive restore and share/export separate. Do not alter a gateway, credential, ruleset, financial model or cloud data. The live writer is a separate workstream. |

## Checks

- Isolated local ledger and authentication-policy tests use only the shipped synthetic fixtures.
- A single simulator workflow compiles once with no Firebase or device identity configuration. It runs exact UI flows: transfer destination search, account provider search/checkmark, category use/persisting an expense, and editor navigation at accessibility text size. Simulator-generated screenshots are uploaded as short-lived CI artifacts.
- Full installed-device acceptance is a separate step after review. No app is installed by this branch.
