# Cross-platform callable client proof: demo only

Stacked on the emulator-tested gateway branch at e909a88 and using the same pure
Swift/Dart shared ledger contract reviewed in PR #6. No direct writer in this
candidate. Existing installed native app, local ledger, Flutter Main, live rules
and financial data are untouched. Explicit online verified state and user
confirmation gate every submit; the session UID/generation is verified before
auth and after the real callable response. Server accepted/replay is authoritative,
stale rejected means refresh and review; unknown outcome retains operation ID
without auto retry or local balance adjustment. No raw response, token or
financial record is logged. The endpoint is an exact loopback demo path; no
runtime production endpoint override.

One Linux CI uses actual emulator-issued Firebase ID tokens as an injected
session provider, invokes the real callable from Dart and Swift Foundation HTTP
transports, then verifies shared receipt IDs and ledger/balance in Firestore
emulator. It demonstrates cross-language create/duplicate/replay/edited
revision, stale and unauthorized requests, explicit confirmation, session
change after a potential commit and recovery by same operation ID. The test
seeds only synthetic data and destroys temporary token fixture files. The SDK
bridges are separate from the injected-lease proof; the Apple Firebase SDK bridge
is compile-gated to the explicit demo flag and still requires Apple integration
verification. Real Flutter/native application views are not yet wired; no
Firebase Functions billing or deployment is enabled. Budget/shortcut/category/
balance gateway routes have separate Phase B test evidence; this transport
accepts only ledger commands at present.
