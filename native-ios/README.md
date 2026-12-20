# Smart Pocket Native Preview

An independent iPhone SwiftUI prototype based on the existing Smart Pocket product structure. The Flutter app is unchanged. Target: iOS 26+, Xcode with the iOS 26+ SDK.

Apple's native Liquid Glass is used for navigation, tab bars and action controls. Transaction rows and budget content keep system surfaces for legibility.

Included: Overview, Activity, Accounts, a sample monthly Budget and Add Transaction, with isolated on-device preview data. Not included: migration from Flutter, Firebase/authentication, recurring entries, report export, editable budgets, or a complete replacement for the Flutter app.

To compile with Xcode on macOS:
```bash
xcodegen generate
xcodebuild -project SmartPocketNative.xcodeproj -scheme SmartPocketNative -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build
```
The compile job does not sign, publish, or install an app.
