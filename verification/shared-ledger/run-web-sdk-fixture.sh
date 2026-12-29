set -euo pipefail
work="$(mktemp -d)"
server=""
trap 'if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; wait "$server" 2>/dev/null || true; fi; rm -rf -- "$work"' EXIT
# Exact version supported by project Firebase Core Web package 2.24.1.
npm install --prefix "$work" --no-audit --no-fund firebase@11.9.1 esbuild@0.25.5
cat > "$work/load.js" <<'JS'
import * as core from "firebase/app";
import * as auth from "firebase/auth";
import * as firestore from "firebase/firestore";
window.firebase_core=core;
window.firebase_auth=auth;
window.firebase_firestore=firestore;
JS
"$work/node_modules/.bin/esbuild" "$work/load.js" --bundle --platform=browser --format=iife --outfile="$work/firebase-sdk.js"
python3 verification/shared-ledger/local_sdk_server.py "$work" &
server=$!
for i in $(seq 1 25); do if curl -fsS http://127.0.0.1:8765/firebase-sdk.js >/dev/null 2>&1; then break; fi; sleep 1; done
curl -fsS http://127.0.0.1:8765/firebase-sdk.js >/dev/null
flutter test --platform chrome --dart-define=SHARED_COMMAND_EMULATOR=true verification/shared-ledger/sdk_web_test.dart
