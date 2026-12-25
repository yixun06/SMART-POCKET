#!/usr/bin/env bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
config="$root/firebase.emulator.json"
candidate="$root/native-ios"
cd "$root"

case "$#:$*" in
  0:) export PREFLIGHT_HOST_ONLY=0 ;;
  1:--host-only) export PREFLIGHT_HOST_ONLY=1 ;;
  *) echo "Usage: bash native-ios/firebase-emulator-preflight.sh [--host-only]" >&2; exit 2 ;;
esac

# Reject inherited configuration that conflicts with this isolated demo.
for key in GCLOUD_PROJECT GOOGLE_CLOUD_PROJECT FIREBASE_PROJECT FIREBASE_PROJECT_ID; do
  if [[ -n "${!key:-}" && "${!key}" != demo-smart-pocket ]]; then
    echo "Emulator preflight requires demo-smart-pocket (${key})." >&2
    exit 1
  fi
done
if [[ -n "${FIREBASE_CONFIG:-}" ||
      "${FIREBASE_AUTH_EMULATOR_HOST-127.0.0.1:9099}" != 127.0.0.1:9099 ||
      "${FIRESTORE_EMULATOR_HOST-127.0.0.1:8080}" != 127.0.0.1:8080 ]]; then
  echo "Emulator preflight requires its fixed local configuration." >&2
  exit 1
fi
python3 - "$config" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as config:
    actual = json.load(config)
expected = {
    "firestore": {"rules": "firestore.rules"},
    "emulators": {
        "auth": {"host": "127.0.0.1", "port": 9099},
        "firestore": {"host": "127.0.0.1", "port": 8080},
        "ui": {"enabled": False},
        "singleProjectMode": True,
    },
}
if actual != expected:
    sys.exit("Emulator preflight requires the checkout rules and fixed loopback bindings.")
PY
if [[ -e "$candidate/LocalFirebase/GoogleService-Info.plist" ||
      -L "$candidate/LocalFirebase/GoogleService-Info.plist" ]]; then
  echo "Use an emulator checkout without a candidate SDK plist." >&2
  exit 1
fi

command -v firebase >/dev/null
node -e 'if (+process.versions.node.split(".")[0] < 22) process.exit(1)'
if [[ "$PREFLIGHT_HOST_ONLY" == 0 ]]; then
  command -v xcodegen >/dev/null
  command -v xcodebuild >/dev/null
  : "${DEVICE:?Set DEVICE to an available iOS 26+ iPhone simulator UDID}"
  if [[ ! "$DEVICE" =~ ^[0-9A-Fa-f-]{36}$ ]]; then
    echo "DEVICE must be a simulator UDID." >&2
    exit 1
  fi
fi

work="$(mktemp -d)"
export DEVICE
export PREFLIGHT_WORK="$work"
export PREFLIGHT_PROJECT="$candidate/SmartPocketFirebaseCandidate.xcodeproj"
export XDG_CONFIG_HOME="$work/config"
export CI=true
unset FIREBASE_TOKEN GOOGLE_APPLICATION_CREDENTIALS

# Start and probe the emulators before paying for the simulator SDK build.
export PREFLIGHT_ROOT="$root"
cat > "$work/run-acceptance.sh" <<'BASH'
set -euo pipefail
candidate="$PREFLIGHT_ROOT/native-ios"
work="$PREFLIGHT_WORK"

python3 "$candidate/firebase-emulator-host-probe.py"
if [[ "$PREFLIGHT_HOST_ONLY" == 1 ]]; then
  exit 0
fi

mkdir -p "$candidate/LocalFirebase"
(cd "$candidate" && xcodegen generate --spec project-firebase.yml)
xcrun simctl bootstatus "$DEVICE" -b
xcodebuild -project "$PREFLIGHT_PROJECT" -scheme SmartPocketNative \
  -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=NO build-for-testing

# Scope the cleartext loopback exception to the unsigned simulator XCTest runner.
runner="$(find "$work/build/Build/Products" -name 'SmartPocketPreviewUITests-Runner.app' -type d -print)"
test -f "$runner/Info.plist"
# XCTest can generate NSAppTransportSecurity itself. Merge rather than adding
# the same dictionary twice. Only the test runner is changed, never the app.
python3 - "$runner/Info.plist" <<'PY'
import pathlib
import plistlib
import sys

path = pathlib.Path(sys.argv[1])
with path.open("rb") as f:
    info = plistlib.load(f)
ats = info.setdefault("NSAppTransportSecurity", {})
if not isinstance(ats, dict):
    raise SystemExit("Unexpected XCTest transport security configuration")
ats["NSAllowsLocalNetworking"] = True
with path.open("wb") as f:
    plistlib.dump(info, f, sort_keys=False)
PY

xcodebuild -project "$PREFLIGHT_PROJECT" -scheme SmartPocketNative \
  -destination "platform=iOS Simulator,id=$DEVICE" -derivedDataPath "$work/build" \
  -parallel-testing-enabled NO -test-timeouts-enabled YES \
  -default-test-execution-time-allowance 180 -maximum-test-execution-time-allowance 240 \
  -only-testing:SmartPocketPreviewUITests/FirebaseEmulatorPreflightTests/testLatestBackupOwnerRulesAndLocalRestore \
  CODE_SIGNING_ALLOWED=NO test-without-building
BASH

touch "$work/emulator-start"
status=0
firebase --non-interactive --project demo-smart-pocket --config "$config" \
  emulators:exec --only auth,firestore 'bash "$PREFLIGHT_WORK/run-acceptance.sh"' || status=$?
if (( status != 0 )); then
  if [[ "$root/firestore-debug.log" -nt "$work/emulator-start" ]]; then
    python3 "$candidate/firebase-emulator-host-probe.py" "$root/firestore-debug.log" || true
  else
    echo "No fresh Firestore emulator log for this run." >&2
  fi
fi
exit "$status"
