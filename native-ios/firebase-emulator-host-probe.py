"""Mac host probe for the isolated demo emulator acceptance runner."""

import base64
import hashlib
import http.client
import json
import re
import sys
import time
import uuid
from pathlib import Path


def request(service, stage, method, path, *, body=None, token=None, expected=200):
    # Direct loopback HTTP: no proxy discovery and no redirect handling.
    port = {"Auth": 9099, "Firestore": 8080}[service]
    connection = http.client.HTTPConnection("127.0.0.1", port, timeout=30)
    headers = {"Content-Type": "application/json"}
    if token:
        headers["Authorization"] = "Bearer " + token
    start = time.monotonic()
    try:
        connection.request(method, path, json.dumps(body) if body is not None else None, headers)
        with connection.getresponse() as response:
            if response.status != expected:
                raise SystemExit(f"Mac host {service} {stage}: HTTP {response.status}")
            result = json.loads(response.read() or b"{}")
    except (OSError, ValueError, http.client.HTTPException) as error:
        raise SystemExit(f"Mac host {service} {stage}: {type(error).__name__}") from None
    finally:
        connection.close()
    print(f"Emulator {service} {stage}: HTTP {expected} ({time.monotonic() - start:.1f}s)", flush=True)
    return result


def warm_up():
    auth = "/identitytoolkit.googleapis.com/v1/accounts:"
    key = "?key=demo-placeholder"
    nonce = uuid.uuid4().hex
    user = request("Auth", "probe signup", "POST", auth + "signUp" + key, body={
        "email": f"host-probe-{nonce}@example.invalid",
        "password": uuid.uuid4().hex,
        "returnSecureToken": True,
    })
    uid, token = user.get("localId"), user.get("idToken")
    if not isinstance(uid, str) or not re.fullmatch(r"[A-Za-z0-9_-]+", uid):
        raise SystemExit("Mac host Auth probe returned an invalid UID.")
    if not isinstance(token, str) or not token:
        raise SystemExit("Mac host Auth probe returned no token.")

    collection = f"/v1/projects/demo-smart-pocket/databases/(default)/documents/users/{uid}/backups"
    document = collection + "/host-probe"
    fields = {"probe": {"stringValue": "smart-pocket-preflight"}}
    request("Firestore", "authenticated probe write", "POST", collection + "?documentId=host-probe",
            body={"fields": fields}, token=token)
    result = request("Firestore", "authenticated probe read", "GET", document, token=token)
    if result.get("fields") != fields or not result.get("updateTime"):
        raise SystemExit("Mac host Firestore read did not return the probe and its update time.")
    request("Firestore", "probe delete", "DELETE", document, token=token)
    # Exact user icon document, synthetic PNG, never using a production project.
    second = request("Auth", "second fixture signup", "POST", auth + "signUp" + key, body={
        "email": f"host-probe-second-{nonce}@example.invalid", "password": uuid.uuid4().hex,
        "returnSecureToken": True,
    })
    foreign = second["idToken"]
    icons = f"/v1/projects/demo-smart-pocket/databases/(default)/documents/users/{uid}/native_icon_assets"
    asset_id = hashlib.sha256(b"v1|account|flutter|fixture").hexdigest()
    icon = icons + "/" + asset_id
    png = base64.b64decode("iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+jD2sAAAAASUVORK5CYII=")
    fields = {
        "version": {"integerValue": "1"}, "kind": {"stringValue": "account"},
        "format": {"stringValue": "png"}, "digest": {"stringValue": hashlib.sha256(png).hexdigest()},
        "png": {"bytesValue": base64.b64encode(png).decode()},
        "updated_at": {"timestampValue": "2026-01-01T00:00:00Z"},
    }
    body = {"fields": fields}
    request("Firestore", "icon owner write", "PATCH", icon, body=body, token=token)
    saved = request("Firestore", "icon owner get", "GET", icon, token=token)
    if saved.get("fields") != fields: raise SystemExit("Icon fixture readback mismatch")
    request("Firestore", "icon owner update", "PATCH", icon, body=body, token=token)
    request("Firestore", "icon foreign get", "GET", icon, token=foreign, expected=403)
    request("Firestore", "icon foreign write", "PATCH", icon, body=body, token=foreign, expected=403)
    request("Firestore", "icon unauthenticated get", "GET", icon, expected=403)
    request("Firestore", "icon owner list blocked", "GET", icons, token=token, expected=403)
    request("Firestore", "icon nested write blocked", "PATCH", icon + "/children/bad", body=body, token=token, expected=403)
    request("Firestore", "icon invalid id", "PATCH", icons + "/bad-id", body=body, token=token, expected=403)
    extra = dict(fields, balance={"integerValue": "123"})
    request("Firestore", "icon extraneous financial field blocked", "PATCH", icon, body={"fields": extra}, token=token, expected=403)
    oversized = dict(fields, png={"bytesValue": base64.b64encode(bytes(65537)).decode()})
    request("Firestore", "icon oversized upload blocked", "PATCH", icon, body={"fields": oversized}, token=token, expected=403)
    missing = dict(fields); missing.pop("digest")
    request("Firestore", "icon missing digest blocked", "PATCH", icon, body={"fields": missing}, token=token, expected=403)
    changed_kind = dict(fields, kind={"stringValue": "category"})
    request("Firestore", "icon kind mutation blocked", "PATCH", icon, body={"fields": changed_kind}, token=token, expected=403)
    request("Firestore", "icon delete blocked", "DELETE", icon, token=token, expected=403)
    after = request("Firestore", "icon owner final get", "GET", icon, token=token)
    if after.get("fields") != fields: raise SystemExit("Rejected operation changed icon fixture")
    request("Auth", "second fixture account delete", "POST", auth + "delete" + key, body={"idToken": foreign})
    request("Auth", "probe account delete", "POST", auth + "delete" + key, body={"idToken": token})


def summarize_log(path):
    # Emit only fixed labels and counts. Raw emulator lines can contain request data.
    content = Path(path).read_text(encoding="utf-8", errors="replace")
    markers = {
        "HTTP/1 connections": r"Detected non-HTTP/2 connection",
        "HTTP/2 connections": r"Detected HTTP/2 connection",
        "permission denials": r"PERMISSION_DENIED",
        "timeouts": r"DEADLINE_EXCEEDED|timed out|TimeoutException",
        "exceptions": r"\b[\w.]+Exception\b",
        "severe or fatal": r"\bSEVERE\b|\bFATAL\b",
    }
    print("Firestore emulator log counts (including host probe traffic):")
    for label, pattern in markers.items():
        print(f"  {label}: {len(re.findall(pattern, content, re.IGNORECASE))}")


if __name__ == "__main__":
    if len(sys.argv) == 1:
        warm_up()
    else:
        summarize_log(sys.argv[1])
