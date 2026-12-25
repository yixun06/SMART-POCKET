#!/usr/bin/env bash
set -euo pipefail
: "${DEVICE:?Set DEVICE to a simulator UDID}"
[[ "$DEVICE" =~ ^[0-9A-Fa-f-]{36}$ ]]
work="$(mktemp -d)"
mkdir -p "$work/App" "$work/Tests"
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
  ProbeUITests:
    type: bundle.ui-testing
    platform: iOS
    sources: [Tests]
    dependencies:
      - target: ProbeApp
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: com.yixun.smartpocket.keychainprobe.uitests
        GENERATE_INFOPLIST_FILE: YES
        SWIFT_VERSION: "5.0"
schemes:
  ProbeApp:
    build:
      targets:
        ProbeApp: all
    test:
      targets: [ProbeUITests]
YAML
cat > "$work/App/ProbeApp.swift" <<'SWIFT'
import SwiftUI
@main struct ProbeApp: App {
    var body: some Scene { WindowGroup { Text("Simulator keychain probe") } }
}
SWIFT
cat > "$work/Tests/ProbeUITests.swift" <<'SWIFT'
import Foundation
import XCTest
import Security
final class ProbeUITests: XCTestCase {
    func testSimulatorRunnerCanStoreSyntheticKeychainItem() throws {
        let service = "smart-pocket-simulator-probe-" + UUID().uuidString
        let value = Data("synthetic-only".utf8)
        let lookup: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                     kSecAttrService as String: service,
                                     kSecAttrAccount as String: "fixture"]
        defer { SecItemDelete(lookup as CFDictionary) }
        var insert = lookup
        insert[kSecValueData as String] = value
        let add = SecItemAdd(insert as CFDictionary, nil)
        XCTAssertEqual(add, errSecSuccess, "Simulator test runner keychain add OSStatus")
        var query = lookup
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        XCTAssertEqual(SecItemCopyMatching(query as CFDictionary, &item), errSecSuccess)
        XCTAssertEqual(item as? Data, value)
        XCTAssertEqual(SecItemDelete(lookup as CFDictionary), errSecSuccess)
    }
}
SWIFT
(cd "$work" && xcodegen generate)
xcrun simctl bootstatus "$DEVICE" -b
# Simulator-only ad hoc code signing. No Apple account or physical-device signing.
xcodebuild -project "$work/SmartPocketSimulatorKeychainProbe.xcodeproj" -scheme ProbeApp \
  -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  -parallel-testing-enabled NO -test-timeouts-enabled YES -default-test-execution-time-allowance 60 \
  -maximum-test-execution-time-allowance 90 test
