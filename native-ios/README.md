# Smart Pocket Native Preview

An independent iPhone SwiftUI prototype based on the existing Smart Pocket product structure. The Flutter app is unchanged. Target: iOS 26+, Xcode with the iOS 26+ SDK.

Apple's native Liquid Glass is used for navigation, tab bars and action controls. Transaction rows and budget content keep system surfaces for legibility.

Included: Overview, Activity, Accounts, detailed and Lazy entries, signed investment updates, category and shortcut management, monthly budgets, recurring plans, local profile and allocation goals, native JSON backup/restore, synthetic Flutter schema 2 migration, PDF monthly reports, and an isolated cloud-backup sandbox. No production Firebase or user account is connected. This is not yet a signed or installable replacement for Flutter.

## Acceptance checkpoint (2026-12-25)

At `dbf197613a74d7dac50aca559d276b7221b1bd61`, [unsigned iPhone compile and 33 domain tests](https://github.com/yixun06/SMART-POCKET/actions/runs/51687599605) passed. [Five actual simulator tests](https://github.com/yixun06/SMART-POCKET/actions/runs/51687599569) also passed: native and Flutter JSON via actual file URLs using the app's own document reader (RM125 and RM57 respectively), PDF rendering with exact totals and multiple pages, synthetic cloud owner isolation/restore, profile persistence, and account allocation goals.

The system Files picker has previously timed out in cloud XCTest; actual native export succeeded earlier, but native restore, Flutter import via picker, and PDF export via picker are not yet fully certified. The full regression runs core tests and then the separate required Files gate, with bounded test timeouts and separate screenshots. A passing core alone does not certify Files UI. The final visual review covers Home, Accounts, transaction entry, Stats and Settings in light and dark.

The sandbox is in-memory and has no production Firebase login, Google sign-in, password recovery or real cloud sync. Actual account configuration, biometric device behavior and production data migration must be separately authorized and verified. Do not put real credentials or real financial backups into this public repository. Physical installation and signing have not been performed.

To compile with Xcode on macOS:
```bash
xcodegen generate
xcodebuild -project SmartPocketNative.xcodeproj -scheme SmartPocketNative -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```
The compile job does not sign, publish, or install an app.
