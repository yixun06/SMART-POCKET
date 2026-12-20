# Native preview design review

This pass retains Smart Pocket's original mobile navigation, balance gradient, shortcuts, transaction categories and workflows. It uses system navigation, sheets, segmented pickers and glass buttons; content remains on opaque adaptive surfaces. Shared cards have a quieter continuous shape and more breathing room, numbers use tabular digits where adjusted, and compact shortcut/category grids reflow at accessibility text sizes. Transaction entry offers a keyboard Done action and hides the bottom save control while editing, so it does not cover form fields. These are presentation changes, not financial-rule changes.

Apple guidance: https://developer.apple.com/design/human-interface-guidelines/materials and https://developer.apple.com/documentation/technologyoverviews/adopting-liquid-glass. Standard system controls adapt to display accommodations, but this preview still needs device verification with VoiceOver, largest Dynamic Type, Increase Contrast, Reduce Motion and Reduce Transparency in both appearances.

## Separate product decisions and tests

The following pre-existing gaps require product-owner decisions before implementation; this visual pass does not approve or change them.

- Lazy entry does not implement the original allocation workflow. Agree allocation preview, rounding, account selection and save behavior; test distribution, rounding, editing and insufficient balances against Flutter.
- The original budget-overrun prompt is not reproduced. Agree when it appears and whether the user can proceed; test below, at and above budget, edits and month boundaries.
- Preview transaction attribution uses fixed account names rather than stable account IDs. Agree rename and attribution behavior; test renamed accounts, duplicate names, historical entries and transfers.

The preview is not full legacy parity. Account and other preview state may be ephemeral; cloud, authentication and production data integrations are absent. Real-user data was not used. Simulator screenshots represent synthetic preview data and do not establish production behavior.

## Verification still required

Run the existing XCUITest entry-point flow and the added keyboard and Lazy/dark checks on iOS 26+; review all screenshots against `outputs/system_functionality_screenshots` and the earlier simulator baseline. Separately inspect long names, narrow devices, accessibility text sizes, VoiceOver order, keyboard focus, light/dark contrast and display accommodations. An XCUITest pass alone does not establish visual or accessibility acceptance.

The navigation and grouped-row refinement keeps the system tab bar and existing financial behavior. Home and ledger rows share a quiet grouped surface and pressed state; Accounts uses a grouped list, and category symbols are lighter. Simulator visual review, wider interaction coverage, and Dynamic Type verification are still required for this change.
