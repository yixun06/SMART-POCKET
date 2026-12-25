#!/usr/bin/env bash
set -euo pipefail
: "${DEVICE:?Set DEVICE to a simulator UDID}"
[[ "$DEVICE" =~ ^[0-9A-Fa-f-]{36}$ ]]
work="$(mktemp -d)"
bundle="com.yixun.smartpocket.keychainprobe"
installed=0
cleanup() {
  if [[ "$installed" == 1 ]]; then
    xcrun simctl terminate "$DEVICE" "$bundle" >/dev/null 2>&1 || true
    xcrun simctl uninstall "$DEVICE" "$bundle" >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT
mkdir -p "$work/App"
cat > "$work/project.yml" <<'YAML'
name: SmartPocketSimulatorKeychainProbe
options:
  deploymentTarget:
    iOS: "26.0"
targets:
  ProbeApp:
    type: application
    platform: iOS
    sources: [App]
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.yixun.smartpocket.keychainprobe
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_VERSION: "5.0"
        INFOPLIST_KEY_UILaunchScreen_Generation: YES
schemes:
  ProbeApp:
    build:
      targets:
        ProbeApp: all
YAML
cat > "$work/App/ProbeApp.swift" <<'SWIFT'
import Foundation
import Security
import SwiftUI

@main struct ProbeApp: App {
    init() {
        // A real simulator app process; no XCTest or Accessibility initialization.
        let service = "smart-pocket-simulator-probe-" + UUID().uuidString
        let expected = Data("synthetic-only".utf8)
        let lookup: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: service,
                                    kSecAttrAccount as String: "fixture"]
        defer { SecItemDelete(lookup as CFDictionary) }
        var insert = lookup
        insert[kSecValueData as String] = expected
        let add = SecItemAdd(insert as CFDictionary, nil)
        var query = lookup
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let read = SecItemCopyMatching(query as CFDictionary, &item)
        let matches = (item as? Data) == expected
        let delete = SecItemDelete(lookup as CFDictionary)
        let absent = SecItemCopyMatching(query as CFDictionary, nil)
        let report: [String: Any] = [
            "add": Int(add), "read": Int(read), "matches": matches,
            "delete": Int(delete), "absent": Int(absent)
        ]
        do {
            let directory = try FileManager.default.url(for: .documentDirectory,
                in: .userDomainMask, appropriateFor: nil, create: true)
            let bytes = try JSONSerialization.data(withJSONObject: report)
            try bytes.write(to: directory.appendingPathComponent("keychain-probe.json"), options: .atomic)
        } catch {
            print("Synthetic probe report failed: \(error)")
        }
    }
    var body: some Scene { WindowGroup { Text("Simulator keychain probe") } }
}
SWIFT
(cd "$work" && xcodegen generate)
xcrun simctl bootstatus "$DEVICE" -b
# Simulator-only ad hoc code signing. No Apple account or physical-device signing.
xcodebuild -project "$work/SmartPocketSimulatorKeychainProbe.xcodeproj" -scheme ProbeApp \
  -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  build
xcrun simctl install "$DEVICE" "$work/build/Build/Products/Debug-iphonesimulator/ProbeApp.app"
installed=1
container="$(xcrun simctl get_app_container "$DEVICE" "$bundle" data)"
report="$container/Documents/keychain-probe.json"
# A fresh result must be written by this launch.
if [[ -e "$report" ]]; then
  echo "Unexpected pre-existing simulator probe result." >&2
  exit 1
fi
xcrun simctl launch "$DEVICE" "$bundle"
for attempt in {1..60}; do
  [[ -f "$report" ]] && break
  sleep 1
done
test -f "$report" || { echo "Simulator app never wrote the keychain report." >&2; exit 1; }
python3 - "$report" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as f:
    actual = json.load(f)
expected = {"add": 0, "read": 0, "matches": True, "delete": 0, "absent": -25300}
print("Simulator app Keychain probe result:", json.dumps(actual, sort_keys=True))
if actual != expected:
    sys.exit("Simulator app Keychain probe failed.")
print("Simulator app Keychain probe PASS (add, read, match, delete and absence)")
PY
