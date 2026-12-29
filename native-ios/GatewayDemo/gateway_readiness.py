"""Native CI only: prove the real disposable callable worker is ready, not simply that
Auth/Firestore ports are open. All addresses/project/auth configuration are fixed
emulator values. No ledger command writes or actual data; never log fixture tokens.
"""
from __future__ import annotations
import http.client
import json
import os
import time
import uuid

PROJECT = "demo-smart-pocket"
ROOT = f"/v1/projects/{PROJECT}/databases/(default)/documents/users"
ROUTE = f"/{PROJECT}/us-central1/"


def request(port: int, method: str, path: str, *, body=None, token=None, timeout=20.0):
    if port not in {9099, 8080, 5001} or not path.startswith("/"):
        raise RuntimeError("Unexpected non-emulator endpoint")
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    conn = http.client.HTTPConnection("127.0.0.1", port, timeout=timeout)
    try:
        conn.request(method, path, body=None if body is None else json.dumps(body), headers=headers)
        response = conn.getresponse()
        data = response.read(1_000_001)
        if len(data) > 1_000_000:
            raise RuntimeError("Readiness response exceeds bound")
        # An absent route may return HTML during emulator startup.
        try:
            parsed = json.loads(data or b"{}")
        except json.JSONDecodeError:
            parsed = {}
        return response.status, parsed
    finally:
        conn.close()


def require_environment():
    required = {"GCLOUD_PROJECT": PROJECT, "GOOGLE_CLOUD_PROJECT": PROJECT,
                "FIREBASE_AUTH_EMULATOR_HOST": "127.0.0.1:9099", "FIRESTORE_EMULATOR_HOST": "127.0.0.1:8080"}
    if any(os.environ.get(k) != v for k, v in required.items()):
        raise RuntimeError("Refusing readiness outside exact local demo emulator")
    if os.environ.get("GOOGLE_APPLICATION_CREDENTIALS") or os.environ.get("FIREBASE_TOKEN"):
        raise RuntimeError("Unexpected production credential environment")


def main():
    require_environment()
    s, fixture = request(9099, "POST", "/identitytoolkit.googleapis.com/v1/accounts:signUp?key=demo",
                         body={"email": f"native-readiness-{uuid.uuid4().hex}@example.invalid",
                               "password": uuid.uuid4().hex, "returnSecureToken": True})
    if s != 200 or not fixture.get("localId") or not fixture.get("idToken"):
        raise RuntimeError(f"Synthetic Auth fixture unavailable (HTTP {s})")
    uid, token = fixture["localId"], fixture["idToken"]
    payload = {"data": {"owner": uid, "operation": "native-readiness-empty-projection"}}
    deadline = time.monotonic() + 120
    attempt = 0
    # Only transport/startup-unavailable responses can be retried; a valid
    # callable error or incorrect semantic result is an immediate test failure.
    while True:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise RuntimeError("Native CI startup gate: authenticated callable not ready in 120s; UI not started")
        attempt += 1
        try:
            status, result = request(5001, "POST", ROUTE + "readAssetProjection", body=payload,
                                     token=token, timeout=min(20.0, remaining))
        except (ConnectionError, TimeoutError, http.client.RemoteDisconnected):
            status, result = 0, {}
        if status == 200:
            if result.get("result") != {"mode": "detailed", "totalMinor": 0, "liquidMinor": 0, "entityCount": 0}:
                raise RuntimeError("Readiness: empty owner projection returned unexpected result")
            break
        if status not in {0, 404, 502, 503, 504}:
            code = result.get("error", {}).get("status", "unknown")
            raise RuntimeError(f"Readiness: unexpected callable result HTTP {status} code {code}")
        print(f"Waiting for read-only callable startup: attempt {attempt}, HTTP {status}", flush=True)
        time.sleep(min(3, max(0, deadline - time.monotonic())))
    # Exercise the actual mutation endpoint without writing: a fully
    # authenticated deliberately invalid envelope (no expected/desired) must
    # be rejected before any transaction or receipt is created.
    status, result = request(5001, "POST", ROUTE + "submitLedgerCommand", token=token,
                             body={"data": {"owner": uid, "operation": "native-readiness-reject",
                                            "transaction": "no-post", "expected": None, "desired": None}}, timeout=30)
    if status != 400 or result.get("error", {}).get("status") != "INVALID_ARGUMENT":
        raise RuntimeError(f"Readiness: actual mutation route did not reject invalid fixture (HTTP {status})")
    for collection in ("transactions", "ledger_command_receipts"):
        # The literal owner bypass is local Firestore emulator Admin access only.
        s, empty = request(8080, "GET", f"{ROOT}/{uid}/{collection}", token="owner")
        if s != 200 or empty.get("documents"):
            raise RuntimeError("Readiness: invalid command unexpectedly changed the synthetic ledger")
    print(f"PASS: actual authenticated callable startup ready (attempt {attempt}); zero projection, invalid mutation rejected, zero rows/receipts", flush=True)


if __name__ == "__main__":
    main()
