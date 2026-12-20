# Smart Pocket native iOS parity preview

This is a parallel SwiftUI design preview, not a replacement for the Flutter app. The design is based on the original Flutter mobile screenshots in outputs/system_functionality_screenshots and a read-only walkthrough of the deployed UI after authorized signup with synthetic test data. Exact original mobile layout references are the committed phone screenshots, not the desktop browser viewport. Product flows keep the original Home / Accounts / + / Stats / Settings navigation, gradient balance summary, shortcuts and transaction order while translating actions to system tabs, sheets, forms, menus, date pickers and Liquid Glass controls.

Scope: overview, mode-specific transaction entry, expense/income/transfer preview, history filters, account and asset grouping, analytics and Settings interactions with synthetic local data. This preview does not connect to Firebase, use any real financial records, sign or install to a physical device. Authentication, true cloud backup/restore, biometric security, report export and other backend-dependent flows remain out of scope for this preview and do not imply production parity.

Simulator checks must succeed and screenshots must be visually compared on phone dimensions before design review. The original Flutter main is unchanged.
