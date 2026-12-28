#!/usr/bin/env python3
# Run locally inside a private directory. Never upload the resulting configured app.
import argparse
import os
import plistlib
from pathlib import Path
import re
import shutil

parser = argparse.ArgumentParser()
parser.add_argument("--app", type=Path, required=True)
parser.add_argument("--firebase-config", type=Path, required=True)
parser.add_argument("--acceptance-config", type=Path, required=True)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()

def require(condition):
    if not condition:
        raise SystemExit("Private acceptance configuration or unsigned app validation failed.")

os.umask(0o077)
app = args.app.resolve()
output = args.output.resolve()
require(app.is_dir() and app.suffix == ".app")
require(output.suffix == ".app" and not output.exists() and app not in output.parents)
require(not (app / "embedded.mobileprovision").exists())
require(not (app / "GoogleService-Info.plist").exists())
require(not (app / "GoogleDeviceAcceptance.plist").exists())
for path in app.rglob("*"):
    if path.is_symlink():
        require(path.resolve().is_relative_to(app))
info = plistlib.loads((app / "Info.plist").read_bytes())
firebase = plistlib.loads(args.firebase_config.read_bytes())
acceptance = plistlib.loads(args.acceptance_config.read_bytes())
base = "com.yixun.smartpocket.nativepreview"
target = acceptance.get("BundleID", "")
require(info.get("CFBundleIdentifier") == base)
require(target == base or re.fullmatch(r"XTL-[A-Z0-9]{10}\.com\.yixun\.smartpocket\.nativepreview", target))
require(firebase.get("BUNDLE_ID") == target)
require(firebase.get("PROJECT_ID") == acceptance.get("ProjectID") == "smart-pocket-a58e0")
require(firebase.get("GOOGLE_APP_ID") and firebase["GOOGLE_APP_ID"] == acceptance.get("GoogleAppID"))
client = firebase.get("CLIENT_ID", "")
scheme = firebase.get("REVERSED_CLIENT_ID", "")
require(client.endswith(".apps.googleusercontent.com") and scheme == ".".join(client.split(".")[::-1]))
for key in ("ExpectedFirebaseUID", "ExpectedGoogleProviderUID"):
    value = acceptance.get(key)
    require(isinstance(value, str) and value and value == value.strip() and "/" not in value)
url_types = info.setdefault("CFBundleURLTypes", [])
require(not any(scheme in entry.get("CFBundleURLSchemes", []) for entry in url_types))
url_types.append({"CFBundleURLSchemes": [scheme], "CFBundleTypeRole": "Editor"})
# Deliberately retain original bundle identifier here: xtool deterministically
# rewrites it to its provisioned XTL namespace. Runtime checks enforce target.
shutil.copytree(app, output, symlinks=True)
(output / "Info.plist").write_bytes(plistlib.dumps(info))
(output / "GoogleService-Info.plist").write_bytes(plistlib.dumps(firebase))
(output / "GoogleDeviceAcceptance.plist").write_bytes(plistlib.dumps(acceptance))
print("Configured local acceptance app. Keep private; do not upload.")
