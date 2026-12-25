"""Mac host probe for the isolated demo emulator acceptance runner."""

import http.client
import json
import re
import sys
import time
import uuid
from pathlib import Path


def request(service, stage, method, path, *, body=None, token=None):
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
            if response.status != 200:
                raise SystemExit(f"Mac host {service} {stage}: HTTP {response.status}")
            result = json.loads(response.read() or b"{}")
    except (OSError, ValueError, http.client.HTTPException) as error:
        raise SystemExit(f"Mac host {service} {stage}: {type(error).__name__}") from None
    finally:
        connection.close()
    print(f"Mac host {service} {stage}: HTTP 200 ({time.monotonic() - start:.1f}s)", flush=True)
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
