"""Export only non-sensitive metadata from exact Xcode build-service IPS reports."""

import json
import pathlib
import re
import sys

source, destination = map(pathlib.Path, sys.argv[1:])
destination.mkdir(parents=True, exist_ok=True)
processes = {"XCBBuildService", "XcodeBuildService"}
summaries = []
for path in sorted(source.glob("*.ips")):
    # Check the filename first, then the process identity in the report itself.
    if not any(path.name.startswith(name + "-") or path.name.startswith(name + "_") for name in processes):
        continue
    try:
        lines = path.read_text(encoding="utf-8").splitlines()
        decoder = json.JSONDecoder()
        _, end = decoder.raw_decode("\n".join(lines))
        report = json.loads("\n".join(lines)[end:].strip())
        process = report.get("procName")
        if process not in processes:
            continue
        exception = report.get("exception") or {}
        kind = exception.get("type", "") if isinstance(exception, dict) else ""
        # Only standardized exception tokens are retained; never export raw reports.
        if not isinstance(kind, str) or not re.fullmatch(r"EXC_[A-Z0-9_]+", kind):
            kind = "unavailable"
        summaries.append({"process": process, "exception_type": kind})
    except (OSError, UnicodeError, ValueError, AttributeError):
        continue

if summaries:
    (destination / "build-service-summary.json").write_text(
        json.dumps(summaries, indent=2) + "\n", encoding="utf-8"
    )
print(f"Matching build-service crash reports summarized: {len(summaries)} (raw reports excluded)")
