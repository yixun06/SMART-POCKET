# Native editor controls · layout acceptance

Base: installed native UI/read-only candidate e5999bb9a86351e43abd8c33758222822613014b.
This is UI-only. Using an editor does not enable cloud writes.

| Surface | Interaction reviewed / implemented |
| --- | --- |
| Home and All Transactions | Keep tab Add, contextual shortcuts, grouped history and period/date filters. New and Edit Transaction now use top Cancel / Save in both modes; keyboard Done is not a second save. No bottom action covering date or note. |
| Detailed and quick entry | Short type selector, adaptive at accessibility sizes. Only favorite and selected categories on the form; “See all” opens a searchable, checked list. Source and destination open independent searchable account lists grouped by type, without repeating the current account. Existing eligibility, same-account guard, budget review and save callbacks are unchanged. |
| Accounts | Detailed Accounts puts + on the heading and filters next to the list, ahead of summary/goal panels. Add/Edit Account share top Cancel / Save and opaque header. Changing account type still changes its provider catalog; bank, wallet, investment and cash retain their options. Provider chooser has search, group headings, checkmark, Other and custom name. Photos, PNG/JPG from Files and reset-to-default stay next to the draft icon. |
| Account adjustments, investment, allocation goals | Top Save (or Review before an investment change); existing balance constraints and the investment confirmation remain. Presets, account filtering, toggles and goal feedback remain next to what they affect. |
| Settings and categories | Profile and category editors use top Cancel / Save. Category management keeps search, Add, per-category edit and removal. Choosing a replacement uses a searchable list; final destructive confirmation explicitly names the category. Small settings choices (currency, appearance, operating mode etc.) remain contextual rather than a separate search screen. |
| Shortcuts and recurring | Add/edit use top Cancel / Save. Long category, account and destination menus use the common searchable selector and preserve optional Clear. Execute/Record is intentionally separate from saving the shortcut definition. Recurring plans use compact editable rows, status badges, trailing amounts, a secondary actions menu, and top +. Pause/resume, remove and run due now require separate confirmation. Run Due Now is disabled when no active plan meets the ledger’s due-date conditions. |
| Stats/budgets/reports | Budget entry continues to use the system alert's Cancel / Save; report month/filter and share/export actions remain contextual, not generic Save buttons. |
| Authentication, live ledger, backup, import, PDF and files | Reviewed existing screen entry points. Keep sign-in/out, cloud draft controls, document pickers, destructive restore and share/export separate. Do not alter a gateway, credential, ruleset, financial model or cloud data. The live writer is a separate workstream. |

## Owner-confirmed control rules

- All editing forms in this branch ask before submit or discard. Save → Confirm Save or Keep Editing; Cancel → Discard Changes or Keep Editing. Keep Editing preserves the draft; swiping cannot silently discard it. Investment Review keeps its separate value-change confirmation. System pickers use Close to leave without changing a selection; selecting a value only changes the draft.
- Account, category, and provider selections use one bounded sheet detent (65% of available height capped at 500 pt; 76% capped at 600 pt for accessibility). The results scroll inside it, not inside the form. Native compact-mode adaptations can differ in landscape and with the software keyboard.
- Manage Categories now keeps the search and type filter together above a plain scrolling list. Section counts sit beside headings. Edit is the row's primary action; deletion lives under swipe, long press and a named VoiceOver action, with no full-swipe delete.

## Checks

- Isolated local ledger and authentication-policy tests use only the shipped synthetic fixtures.
- A single simulator workflow compiles once with no Firebase or device identity configuration. It runs exact UI flows: transfer destination search, account provider search/checkmark, category use/persisting an expense, and editor navigation at accessibility text size. Simulator-generated screenshots are uploaded as short-lived CI artifacts.
- Full installed-device acceptance is a separate step after review. No app is installed by this branch.
