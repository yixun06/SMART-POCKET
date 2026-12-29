# Provider-aware account credential candidate

Intended branch base: native personal/live-read candidate e5999bb. No production services, rules or accounts are needed to run these checks.

## What changes

Flutter Settings shows actions based on the signed-in Firebase provider set. For a password-only account, the existing password is checked before Firebase sends a change-of-email verification. Sending a message does not change the profile. After the user acts on the verification link, an explicit check reloads Firebase Auth: the app compares the verified email in a refreshed ID token against Auth's current user, checks the unchanged owner, and updates just the email and timestamp on an existing Firestore profile. Unknown fields are preserved. After a restart, sign in with the verified address if Firebase asks, and choose **Check verified email**. A verified address is a contact field, never a ledger ownership key.

Only an already-linked password provider can rotate its Firebase password after reauthentication. The app does not create/link providers, handle a Google password, or silently change the Firebase email of a multi-provider identity. The native personal app stays Google-only: its read-only capability checks the accepted UID, actual Firebase user and linked Google subject against the existing private pin. Mixed Google/password accounts may be distinguished but get no native mutation API. The existing native Settings UI is unchanged; this is a capability for integration, not a new production email/password provider.

## Isolated acceptance

Use a disposable Auth/Firestore emulator instance. The harness accepts **only** fixed loopback endpoints and the literal demo project in firebase.json; no real identity, remote DB, API key or financial record is required.

    firebase emulators:exec --only auth,firestore --config verification/account-auth/firebase.json --project demo-smart-pocket-auth "dart verification/account-auth/emulator.dart"
    swiftc native-ios/Sources/NativeAccountCredentialStatus.swift verification/account-auth/native_policy.swift -o /tmp/sp-test-native-policy
    /tmp/sp-test-native-policy

The Dart REST fixture uses the same credential workflow as the Flutter SDK adapter, sends real emulator email action codes and runs profile writes through an authenticated emulator & test rules. It checks errors and state before and after verification, owner changes, unchanged unrelated fields, code reuse, password rotation and Google-only capability. No real email is delivered, and the pure native check does not compile Firebase for iOS. A macOS SDK build and a future interactive Firebase email/password test identity are distinct acceptance steps. Never use the owner's real Google account to exercise password rotation.

The narrow Firestore rule is a **test fixture**, not a replacement for the app's rules. Legacy clients with broad owner-write rules may still set profile metadata themselves. No service should trust that metadata for authorization. Enforcing verified contact fields at storage level requires a separate backwards-compatible rules review, including onboarding, existing profiles and old Flutter writers.

Documentation: [Flutter Firebase user management](https://firebase.google.com/docs/auth/flutter/manage-users), [Auth emulator](https://firebase.google.com/docs/emulator-suite/connect_auth).
